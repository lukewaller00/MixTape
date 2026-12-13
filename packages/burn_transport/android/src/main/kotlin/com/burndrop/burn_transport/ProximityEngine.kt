package com.burndrop.burn_transport

import android.content.Context
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.os.Build
import android.os.SystemClock
import android.util.Log
import androidx.core.uwb.RangingParameters
import androidx.core.uwb.RangingResult
import androidx.core.uwb.UwbAddress
import androidx.core.uwb.UwbComplexChannel
import androidx.core.uwb.UwbControleeSessionScope
import androidx.core.uwb.UwbControllerSessionScope
import androidx.core.uwb.UwbDevice
import androidx.core.uwb.UwbManager
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.catch
import kotlinx.coroutines.launch
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.security.SecureRandom
import java.util.concurrent.ConcurrentHashMap
import kotlin.math.abs
import kotlin.math.sqrt

/**
 * Dual-tier head-to-head proximity lock-on detector:
 * - Tier 1 (Same-OS UWB): `androidx.core.uwb` FiRa ranging (<= 0.15 m for 400 ms, or < 0.25 m closing).
 * - Tier 2 (Universal fallback): Filtered BLE RSSI moving average (>= -48 dBm for 600 ms)
 *   with accelerometer bump corroboration (>= -55 dBm for 250 ms within a 300 ms tap window).
 */
internal class ProximityEngine(
    private val context: Context,
    private val permissions: PermissionCoordinator,
    private val onLockOn: (peerId: String, triggerTier: String, distanceMeters: Double?) -> Unit,
    private val onUwbLocalConfigReady: (peerId: String, localConfigBytes: ByteArray) -> Unit,
    private val onError: (code: String, message: String) -> Unit,
) : SensorEventListener {

    companion object {
        private const val TAG = "BurnProximity"
        private const val UWB_CONFIG_VERSION: Byte = 0x01
        private const val UWB_ROLE_CONTROLLER: Byte = 0x01
        private const val UWB_ROLE_CONTROLEE: Byte = 0x02

        // Linear acceleration delta threshold (m/s^2) for a gentle head-to-head phone tap.
        private const val BUMP_ACCEL_THRESHOLD_MPS2 = 4.2f
        private const val RSSI_WINDOW_SIZE = 5
    }

    private data class PeerRssiTracker(
        val samples: ArrayDeque<Int> = ArrayDeque(),
        var sustainStartMs: Long = 0L,
        var bumpSustainStartMs: Long = 0L,
        var lastLockOnMs: Long = 0L,
    )

    private val sensorManager: SensorManager? =
        context.getSystemService(Context.SENSOR_SERVICE) as? SensorManager
    private val rssiTrackers = ConcurrentHashMap<String, PeerRssiTracker>()

    @Volatile
    private var lastBumpTimestampMs: Long = 0L
    private var gravity = floatArrayOf(0f, 0f, SensorManager.GRAVITY_EARTH)
    private var motionActive = false

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private var uwbJob: Job? = null
    private var uwbManager: UwbManager? = null
    private var activeUwbPeerId: String? = null
    private var uwbSustainStartMs: Long = 0L
    private var previousUwbDistance: Double? = null
    private var lastUwbLockOnMs: Long = 0L

    fun isUwbSupported(): Boolean {
        return Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
            context.packageManager.hasSystemFeature("android.hardware.uwb")
    }

    fun startMotionMonitoring() {
        if (motionActive) return
        val sm = sensorManager ?: return
        val sensor = sm.getDefaultSensor(Sensor.TYPE_LINEAR_ACCELERATION)
            ?: sm.getDefaultSensor(Sensor.TYPE_ACCELEROMETER)
            ?: return
        try {
            motionActive = sm.registerListener(this, sensor, SensorManager.SENSOR_DELAY_GAME)
        } catch (e: Exception) {
            Log.w(TAG, "Unable to register accelerometer listener", e)
        }
    }

    fun stopMotionMonitoring() {
        if (!motionActive) return
        try {
            sensorManager?.unregisterListener(this)
        } catch (_: Exception) {
        }
        motionActive = false
        rssiTrackers.clear()
        lastBumpTimestampMs = 0L
    }

    override fun onSensorChanged(event: SensorEvent) {
        val magnitude = if (event.sensor.type == Sensor.TYPE_LINEAR_ACCELERATION) {
            val x = event.values[0]
            val y = event.values[1]
            val z = event.values[2]
            sqrt((x * x + y * y + z * z).toDouble()).toFloat()
        } else {
            // High-pass filter raw accelerometer to isolate transient tap impulse.
            val alpha = 0.8f
            gravity[0] = alpha * gravity[0] + (1 - alpha) * event.values[0]
            gravity[1] = alpha * gravity[1] + (1 - alpha) * event.values[1]
            gravity[2] = alpha * gravity[2] + (1 - alpha) * event.values[2]
            val lx = event.values[0] - gravity[0]
            val ly = event.values[1] - gravity[1]
            val lz = event.values[2] - gravity[2]
            sqrt((lx * lx + ly * ly + lz * lz).toDouble()).toFloat()
        }

        if (magnitude >= BUMP_ACCEL_THRESHOLD_MPS2) {
            lastBumpTimestampMs = SystemClock.elapsedRealtime()
        }
    }

    override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) = Unit

    /**
     * Feeds a BLE advertisement RSSI reading for [peerId] and evaluates Tier 2 lock-on.
     */
    fun recordBleRssi(peerId: String, rssi: Int) {
        if (rssi >= 0 || rssi < -120) return
        val now = SystemClock.elapsedRealtime()
        val tracker = rssiTrackers.computeIfAbsent(peerId) { PeerRssiTracker() }

        synchronized(tracker) {
            tracker.samples.addLast(rssi)
            while (tracker.samples.size > RSSI_WINDOW_SIZE) {
                tracker.samples.removeFirst()
            }
            val avgRssi = tracker.samples.average()

            if (now - tracker.lastLockOnMs < ProtocolConstants.LOCK_ON_COOLDOWN_MS) {
                return
            }

            // Standard Tier 2: moving average >= -48 dBm sustained for 600 ms.
            if (avgRssi >= ProtocolConstants.RSSI_LOCK_THRESHOLD_DBM) {
                if (tracker.sustainStartMs == 0L) {
                    tracker.sustainStartMs = now
                } else if (now - tracker.sustainStartMs >= ProtocolConstants.RSSI_LOCK_SUSTAIN_MS) {
                    tracker.lastLockOnMs = now
                    tracker.sustainStartMs = 0L
                    tracker.bumpSustainStartMs = 0L
                    onLockOn(peerId, "ble_rssi_tap", estimateDistanceFromRssi(avgRssi))
                    return
                }
            } else {
                tracker.sustainStartMs = 0L
            }

            // Motion-corroborated Tier 2: >= -55 dBm sustained for 250 ms with recent bump.
            val recentBump = (now - lastBumpTimestampMs) <= ProtocolConstants.BUMP_CORRELATION_WINDOW_MS
            if (avgRssi >= ProtocolConstants.RSSI_BUMP_THRESHOLD_DBM && recentBump) {
                if (tracker.bumpSustainStartMs == 0L) {
                    tracker.bumpSustainStartMs = now
                } else if (now - tracker.bumpSustainStartMs >= ProtocolConstants.RSSI_BUMP_SUSTAIN_MS) {
                    tracker.lastLockOnMs = now
                    tracker.sustainStartMs = 0L
                    tracker.bumpSustainStartMs = 0L
                    onLockOn(peerId, "ble_rssi_tap", estimateDistanceFromRssi(avgRssi))
                }
            } else if (avgRssi < ProtocolConstants.RSSI_BUMP_THRESHOLD_DBM) {
                tracker.bumpSustainStartMs = 0L
            }
        }
    }

    fun clearPeer(peerId: String) {
        rssiTrackers.remove(peerId)
    }

    /**
     * Starts `androidx.core.uwb` FiRa ranging session for Android <-> Android peers.
     *
     * Binary config format (exchanged via `UWB_CONFIG` / `onUwbLocalConfigReady`):
     * `[ver(1B)=1][role(1B): 1=controller, 2=controlee][addr_len(1B)][addr(2B or 8B)]
     *  [channel(4B)][preamble(4B)][session_id(4B)][session_key_len(1B)][session_key(0..8B)]`
     *
     * Passing an empty [peerConfigBytes] prepares a local FiRa session scope and emits
     * our local config via [onUwbLocalConfigReady]; passing non-empty peer config bytes
     * begins active ranging and fires `onLockOn(peerId, "uwb", distance)` when within 15 cm.
     * Any hardware/API/permission error degrades silently to Tier 2 RSSI+Tap.
     */
    fun startUwbRanging(peerId: String, peerConfigBytes: ByteArray) {
        stopUwbRanging()

        if (!isUwbSupported() || !permissions.isUwbGranted()) {
            Log.i(TAG, "UWB unavailable or UWB_RANGING denied; staying on Tier 2 RSSI+Tap fallback")
            return
        }

        activeUwbPeerId = peerId
        uwbSustainStartMs = 0L
        previousUwbDistance = null

        uwbJob = scope.launch {
            try {
                val manager = uwbManager ?: UwbManager.createInstance(context).also { uwbManager = it }

                if (peerConfigBytes.isEmpty()) {
                    // Prepare controller session and emit local FiRa parameters to share over BLE.
                    val sessionScope: UwbControllerSessionScope = manager.controllerSessionScope()
                    val sessionId = SecureRandom().nextInt() and 0x7FFFFFFF
                    val sessionKey = ByteArray(8).also { SecureRandom().nextBytes(it) }
                    val localConfig = encodeFiraConfig(
                        role = UWB_ROLE_CONTROLLER,
                        address = sessionScope.localAddress.address,
                        channel = sessionScope.uwbComplexChannel.channel,
                        preambleIndex = sessionScope.uwbComplexChannel.preambleIndex,
                        sessionId = sessionId,
                        sessionKeyInfo = sessionKey,
                    )
                    onUwbLocalConfigReady(peerId, localConfig)
                    return@launch
                }

                val remote = decodeFiraConfig(peerConfigBytes)
                if (remote == null) {
                    Log.w(TAG, "Unrecognized UWB config blob (possibly cross-OS); falling back to Tier 2")
                    return@launch
                }

                val peerDevice = UwbDevice(UwbAddress(remote.address))
                if (remote.role == UWB_ROLE_CONTROLLER) {
                    // Remote is controller -> join as controlee.
                    val controleeScope: UwbControleeSessionScope = manager.controleeSessionScope()
                    val localReply = encodeFiraConfig(
                        role = UWB_ROLE_CONTROLEE,
                        address = controleeScope.localAddress.address,
                        channel = remote.channel,
                        preambleIndex = remote.preambleIndex,
                        sessionId = remote.sessionId,
                        sessionKeyInfo = remote.sessionKeyInfo,
                    )
                    onUwbLocalConfigReady(peerId, localReply)

                    val params = RangingParameters(
                        uwbConfigType = RangingParameters.CONFIG_UNICAST_DS_TWR,
                        sessionId = remote.sessionId,
                        subSessionId = 0,
                        sessionKeyInfo = remote.sessionKeyInfo,
                        subSessionKeyInfo = null,
                        complexChannel = UwbComplexChannel(remote.channel, remote.preambleIndex),
                        peerDevices = listOf(peerDevice),
                        updateRateType = RangingParameters.RANGING_UPDATE_RATE_FREQUENT,
                    )
                    collectRangingFlow(peerId, controleeScope.prepareSession(params))
                } else {
                    // Remote is controlee -> run as controller.
                    val controllerScope: UwbControllerSessionScope = manager.controllerSessionScope()
                    val params = RangingParameters(
                        uwbConfigType = RangingParameters.CONFIG_UNICAST_DS_TWR,
                        sessionId = remote.sessionId,
                        subSessionId = 0,
                        sessionKeyInfo = remote.sessionKeyInfo,
                        subSessionKeyInfo = null,
                        complexChannel = controllerScope.uwbComplexChannel,
                        peerDevices = listOf(peerDevice),
                        updateRateType = RangingParameters.RANGING_UPDATE_RATE_FREQUENT,
                    )
                    collectRangingFlow(peerId, controllerScope.prepareSession(params))
                }
            } catch (e: SecurityException) {
                Log.w(TAG, "UWB_RANGING SecurityException; silently using Tier 2", e)
            } catch (e: UnsupportedOperationException) {
                Log.i(TAG, "UWB unsupported on this device/API; silently using Tier 2", e)
            } catch (e: Exception) {
                Log.w(TAG, "UWB ranging error; silently falling back to Tier 2: ${e.message}")
            }
        }
    }

    private suspend fun collectRangingFlow(
        peerId: String,
        flow: kotlinx.coroutines.flow.Flow<RangingResult>,
    ) {
        flow.catch { err ->
            Log.w(TAG, "UWB ranging flow terminated: ${err.message}")
        }.collect { result ->
            if (result is RangingResult.RangingResultPosition) {
                val dist = result.position.distance?.value?.toDouble() ?: return@collect
                evaluateUwbDistance(peerId, dist)
            }
        }
    }

    private fun evaluateUwbDistance(peerId: String, distanceMeters: Double) {
        val now = SystemClock.elapsedRealtime()
        if (now - lastUwbLockOnMs < ProtocolConstants.LOCK_ON_COOLDOWN_MS) {
            previousUwbDistance = distanceMeters
            return
        }

        val prev = previousUwbDistance
        val closingFast = prev != null && (prev - distanceMeters) > 0.04 &&
            distanceMeters < ProtocolConstants.UWB_CLOSING_DISTANCE_METERS
        previousUwbDistance = distanceMeters

        if (distanceMeters <= ProtocolConstants.UWB_LOCK_DISTANCE_METERS) {
            if (uwbSustainStartMs == 0L) {
                uwbSustainStartMs = now
            } else if (now - uwbSustainStartMs >= ProtocolConstants.UWB_LOCK_SUSTAIN_MS) {
                lastUwbLockOnMs = now
                uwbSustainStartMs = 0L
                onLockOn(peerId, "uwb", distanceMeters)
                return
            }
        } else if (closingFast) {
            if (uwbSustainStartMs == 0L) {
                uwbSustainStartMs = now
            } else if (now - uwbSustainStartMs >= 200L) {
                lastUwbLockOnMs = now
                uwbSustainStartMs = 0L
                onLockOn(peerId, "uwb", distanceMeters)
                return
            }
        } else {
            uwbSustainStartMs = 0L
        }
    }

    fun stopUwbRanging() {
        uwbJob?.cancel()
        uwbJob = null
        activeUwbPeerId = null
        uwbSustainStartMs = 0L
        previousUwbDistance = null
    }

    fun dispose() {
        stopUwbRanging()
        stopMotionMonitoring()
        scope.cancel()
    }

    private fun estimateDistanceFromRssi(avgRssi: Double): Double {
        // Rough path-loss estimate for UI visual ripple feedback only.
        val txPowerAt1m = -59.0
        val ratio = (txPowerAt1m - avgRssi) / 22.0
        val raw = Math.pow(10.0, ratio)
        return raw.coerceIn(0.05, 10.0)
    }

    private data class FiraConfig(
        val role: Byte,
        val address: ByteArray,
        val channel: Int,
        val preambleIndex: Int,
        val sessionId: Int,
        val sessionKeyInfo: ByteArray?,
    )

    private fun encodeFiraConfig(
        role: Byte,
        address: ByteArray,
        channel: Int,
        preambleIndex: Int,
        sessionId: Int,
        sessionKeyInfo: ByteArray?,
    ): ByteArray {
        val key = sessionKeyInfo ?: ByteArray(0)
        val total = 1 + 1 + 1 + address.size + 4 + 4 + 4 + 1 + key.size
        val buf = ByteBuffer.allocate(total).order(ByteOrder.BIG_ENDIAN)
        buf.put(UWB_CONFIG_VERSION)
        buf.put(role)
        buf.put(address.size.toByte())
        buf.put(address)
        buf.putInt(channel)
        buf.putInt(preambleIndex)
        buf.putInt(sessionId)
        buf.put(key.size.toByte())
        buf.put(key)
        return buf.array()
    }

    private fun decodeFiraConfig(bytes: ByteArray): FiraConfig? {
        if (bytes.size < 16) return null
        val buf = ByteBuffer.wrap(bytes).order(ByteOrder.BIG_ENDIAN)
        val ver = buf.get()
        if (ver != UWB_CONFIG_VERSION) return null
        val role = buf.get()
        if (role != UWB_ROLE_CONTROLLER && role != UWB_ROLE_CONTROLEE) return null
        val addrLen = buf.get().toInt() and 0xFF
        if (addrLen !in listOf(2, 8) || buf.remaining() < addrLen + 13) return null
        val addr = ByteArray(addrLen)
        buf.get(addr)
        val channel = buf.int
        val preamble = buf.int
        val sessionId = buf.int
        val keyLen = buf.get().toInt() and 0xFF
        if (keyLen > 16 || buf.remaining() < keyLen) return null
        val key = if (keyLen > 0) ByteArray(keyLen).also { buf.get(it) } else null
        return FiraConfig(
            role = role,
            address = addr,
            channel = channel,
            preambleIndex = preamble,
            sessionId = sessionId,
            sessionKeyInfo = key,
        )
    }
}
