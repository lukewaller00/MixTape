package com.burndrop.burn_transport

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.StatFs
import android.provider.OpenableColumns
import android.util.Log
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.PluginRegistry
import java.io.File
import java.util.UUID
import java.util.concurrent.Executors

/**
 * Main Flutter Android plugin entry point implementing Pigeon [TransportHostApi]
 * and dispatching native hardware/radio callbacks to Dart via [TransportFlutterApi]
 * safely on the Android main Looper.
 */
class BurnTransportPlugin :
    FlutterPlugin,
    ActivityAware,
    PluginRegistry.RequestPermissionsResultListener,
    PluginRegistry.NewIntentListener,
    TransportHostApi {

    companion object {
        private const val TAG = "BurnTransportPlugin"
    }

    private val mainHandler = Handler(Looper.getMainLooper())

    private var appContext: Context? = null
    private var activity: Activity? = null
    private var activityBinding: ActivityPluginBinding? = null
    private var flutterApi: TransportFlutterApi? = null

    private var permissions: PermissionCoordinator? = null
    private var proximity: ProximityEngine? = null
    private var bleManager: BleTransportManager? = null
    private var mdnsManager: MdnsDiscoveryManager? = null
    private var offGridManager: OffGridP2pManager? = null

    private var lastTcpPortHint: Long = 0L
    private val studioExecutor = Executors.newSingleThreadExecutor()
    private val pendingSharedFiles = mutableListOf<String>()

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        val ctx = binding.applicationContext
        appContext = ctx
        flutterApi = TransportFlutterApi(binding.binaryMessenger)

        val permCoordinator = PermissionCoordinator(ctx)
        permissions = permCoordinator

        val prox = ProximityEngine(
            context = ctx,
            permissions = permCoordinator,
            onLockOn = { peerId, tier, dist ->
                postToMain {
                    flutterApi?.onProximityLockOn(peerId, tier, dist) {}
                }
            },
            onUwbLocalConfigReady = { peerId, bytes ->
                postToMain {
                    flutterApi?.onUwbLocalConfigReady(peerId, bytes) {}
                }
            },
            onError = { code, message ->
                emitNativeError(code, message)
            },
        )
        proximity = prox

        val mdns = MdnsDiscoveryManager(
            context = ctx,
            onPeerDiscovered = { peer ->
                postToMain { flutterApi?.onPeerDiscovered(peer) {} }
            },
            onPeerLost = { peerId ->
                postToMain { flutterApi?.onPeerLost(peerId) {} }
            },
            onError = { code, message ->
                emitNativeError(code, message)
            },
        )
        mdnsManager = mdns

        bleManager = BleTransportManager(
            context = ctx,
            permissions = permCoordinator,
            proximity = prox,
            onPeerDiscovered = { peer ->
                postToMain { flutterApi?.onPeerDiscovered(peer) {} }
            },
            onPeerLost = { peerId ->
                postToMain { flutterApi?.onPeerLost(peerId) {} }
            },
            onBleControlMessage = { peerId, channel, payload ->
                postToMain {
                    flutterApi?.onBleControlMessage(peerId, channel, payload) {}
                }
            },
            onError = { code, message ->
                emitNativeError(code, message)
            },
        )

        offGridManager = OffGridP2pManager(
            context = ctx,
            permissions = permCoordinator,
            mdns = mdns,
            onPeerDiscovered = { peer ->
                postToMain { flutterApi?.onPeerDiscovered(peer) {} }
            },
            onPeerLost = { peerId ->
                postToMain { flutterApi?.onPeerLost(peerId) {} }
            },
            onP2pChannelOpened = { channelId, peerId ->
                postToMain { flutterApi?.onP2pChannelOpened(channelId, peerId) {} }
            },
            onP2pChannelData = { channelId, data ->
                postToMain { flutterApi?.onP2pChannelData(channelId, data) {} }
            },
            onP2pChannelClosed = { channelId, reason ->
                postToMain { flutterApi?.onP2pChannelClosed(channelId, reason) {} }
            },
            onLinkStateChanged = { state, detail ->
                postToMain { flutterApi?.onLinkStateChanged(state, detail) {} }
            },
            onError = { code, message ->
                emitNativeError(code, message)
            },
        )

        TransportHostApi.setUp(binding.binaryMessenger, this)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        TransportHostApi.setUp(binding.binaryMessenger, null)
        bleManager?.stop()
        mdnsManager?.stop()
        proximity?.dispose()
        offGridManager?.dispose()
        studioExecutor.shutdownNow()
        appContext?.let { BurnTransferForegroundService.stop(it) }

        bleManager = null
        mdnsManager = null
        proximity = null
        offGridManager = null
        permissions = null
        flutterApi = null
        appContext = null
    }

    // -------------------------------------------------------------------------
    // ActivityAware & Permission Callbacks
    // -------------------------------------------------------------------------

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        activity = binding.activity
        activityBinding = binding
        binding.addRequestPermissionsResultListener(this)
        binding.addOnNewIntentListener(this)
        handleShareIntent(binding.activity.intent, notifyFlutter = false)
    }

    override fun onDetachedFromActivityForConfigChanges() {
        activityBinding?.removeRequestPermissionsResultListener(this)
        activityBinding?.removeOnNewIntentListener(this)
        activityBinding = null
        activity = null
    }

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) {
        activity = binding.activity
        activityBinding = binding
        binding.addRequestPermissionsResultListener(this)
        binding.addOnNewIntentListener(this)
    }

    override fun onDetachedFromActivity() {
        activityBinding?.removeRequestPermissionsResultListener(this)
        activityBinding?.removeOnNewIntentListener(this)
        activityBinding = null
        activity = null
    }

    override fun onNewIntent(intent: Intent): Boolean {
        return handleShareIntent(intent, notifyFlutter = true)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ): Boolean {
        return this.permissions?.onRequestPermissionsResult(
            activity,
            requestCode,
            permissions,
            grantResults,
        ) ?: false
    }

    // -------------------------------------------------------------------------
    // TransportHostApi Implementation
    // -------------------------------------------------------------------------

    override fun getCapabilities(callback: (Result<NativeCapabilities>) -> Unit) {
        val perm = permissions
        val ble = bleManager
        val prox = proximity
        val offGrid = offGridManager

        val hasBle = ble?.hasBleHardware() == true
        val hasBleAdv = ble?.hasBleAdvertising() == true
        val hasUwb = prox?.isUwbSupported() == true
        val hasWifiDirect = offGrid?.hasWifiDirect() == true
        val hasHotspot = offGrid?.hasLocalOnlyHotspot() == true
        val hasWifiAware = offGrid?.hasWifiAware() == true
        val hasNearby = offGrid?.hasNearbyConnections() == true

        val btGranted = perm?.isBluetoothGranted() == true
        val uwbGranted = perm?.isUwbGranted() == true
        val nearbyWifiGranted = perm?.isNearbyWifiGranted() == true
        val locationGranted = perm?.isLocationGranted() == true
        val notifGranted = perm?.isNotificationsGranted() == true

        var mask = 0L
        if (hasUwb && uwbGranted) mask = mask or ProtocolConstants.CAP_UWB
        if (hasNearby || hasWifiDirect) mask = mask or ProtocolConstants.CAP_NEARBY_WIFI_P2P
        if (hasHotspot || hasWifiDirect) mask = mask or ProtocolConstants.CAP_HOTSPOT
        if (hasWifiAware) mask = mask or ProtocolConstants.CAP_WIFI_AWARE

        val deviceName = resolveDefaultDeviceName()

        callback(
            Result.success(
                NativeCapabilities(
                    os = TransportOs.ANDROID,
                    deviceName = deviceName,
                    hasBle = hasBle,
                    hasBleAdvertising = hasBleAdv,
                    hasUwb = hasUwb,
                    hasWifiDirect = hasWifiDirect,
                    hasLocalOnlyHotspot = hasHotspot,
                    hasWifiAware = hasWifiAware,
                    hasMultipeer = false,
                    hasNearbyConnections = hasNearby,
                    capabilitiesMask = mask,
                    bluetoothGranted = btGranted,
                    uwbGranted = uwbGranted,
                    nearbyWifiGranted = nearbyWifiGranted,
                    locationGranted = locationGranted,
                    notificationsGranted = notifGranted,
                )
            )
        )
    }

    override fun requestPermissions(callback: (Result<PermissionStatusResult>) -> Unit) {
        val safeCallback = mainCallback(callback)
        val perm = permissions
        if (perm == null) {
            safeCallback(
                Result.success(
                    PermissionStatusResult(
                        bluetoothGranted = false,
                        uwbGranted = false,
                        nearbyWifiGranted = false,
                        locationGranted = false,
                        notificationsGranted = false,
                        permanentlyDenied = false,
                        rationale = "Transport plugin not attached.",
                    )
                )
            )
            return
        }
        perm.requestAll(activity, safeCallback)
    }

    override fun startDiscovery(config: DiscoveryConfig, callback: (Result<Unit>) -> Unit) {
        try {
            lastTcpPortHint = config.tcpPort
            proximity?.startMotionMonitoring()

            if (config.enableBle) {
                bleManager?.start(config)
            }
            if (config.enableMdns) {
                mdnsManager?.start(config)
            }
            offGridManager?.startNearbyDiscovery(config)

            postToMain {
                flutterApi?.onLinkStateChanged("discovering", config.role.name.lowercase()) {}
            }
            callback(Result.success(Unit))
        } catch (e: Exception) {
            Log.w(TAG, "startDiscovery failed", e)
            callback(Result.failure(FlutterError("DISCOVERY_START_FAILED", e.message, null)))
        }
    }

    override fun stopDiscovery(callback: (Result<Unit>) -> Unit) {
        try {
            bleManager?.stop()
            mdnsManager?.stop()
            offGridManager?.stopNearbyDiscovery()
            proximity?.stopUwbRanging()
            proximity?.stopMotionMonitoring()
            postToMain {
                flutterApi?.onLinkStateChanged("idle", null) {}
            }
            callback(Result.success(Unit))
        } catch (e: Exception) {
            Log.w(TAG, "stopDiscovery warning", e)
            callback(Result.success(Unit))
        }
    }

    override fun connectBlePeer(peerId: String, callback: (Result<Unit>) -> Unit) {
        val safeCallback = mainCallback(callback)
        val ble = bleManager
        if (ble == null) {
            safeCallback(Result.failure(FlutterError("NOT_READY", "BLE manager unavailable", null)))
            return
        }
        ble.connectPeer(peerId, safeCallback)
    }

    override fun sendBleControlMessage(
        peerId: String,
        channel: String,
        payload: ByteArray,
        callback: (Result<Unit>) -> Unit,
    ) {
        val safeCallback = mainCallback(callback)
        val ble = bleManager
        if (ble == null) {
            safeCallback(Result.failure(FlutterError("NOT_READY", "BLE manager unavailable", null)))
            return
        }
        val charUuid = when (channel.lowercase()) {
            "handshake" -> ProtocolConstants.CHAR_HANDSHAKE_UUID
            "control" -> ProtocolConstants.CHAR_CONTROL_UUID
            else -> {
                safeCallback(
                    Result.failure(
                        FlutterError("INVALID_CHANNEL", "Unknown BLE channel '$channel'", null)
                    )
                )
                return
            }
        }
        ble.sendMessage(peerId, charUuid, payload, safeCallback)
    }

    override fun disconnectBlePeer(peerId: String, callback: (Result<Unit>) -> Unit) {
        bleManager?.disconnectPeer(peerId)
        callback(Result.success(Unit))
    }

    override fun startUwbRanging(
        peerId: String,
        peerConfigBytes: ByteArray,
        callback: (Result<Unit>) -> Unit,
    ) {
        // Degrades silently to Tier 2 RSSI+Tap if UWB hardware or permission is missing.
        proximity?.startUwbRanging(peerId, peerConfigBytes)
        callback(Result.success(Unit))
    }

    override fun stopUwbRanging(callback: (Result<Unit>) -> Unit) {
        proximity?.stopUwbRanging()
        callback(Result.success(Unit))
    }

    override fun startLocalHotspot(callback: (Result<HotspotCredentials>) -> Unit) {
        val safeCallback = mainCallback(callback)
        val offGrid = offGridManager
        if (offGrid == null) {
            safeCallback(Result.failure(FlutterError("NOT_READY", "Off-grid manager unavailable", null)))
            return
        }
        offGrid.startLocalHotspot(lastTcpPortHint, safeCallback)
    }

    override fun stopLocalHotspot(callback: (Result<Unit>) -> Unit) {
        offGridManager?.stopLocalHotspot()
        callback(Result.success(Unit))
    }

    override fun joinHotspot(
        ssid: String,
        passphrase: String,
        callback: (Result<Boolean>) -> Unit,
    ) {
        val safeCallback = mainCallback(callback)
        val offGrid = offGridManager
        if (offGrid == null) {
            safeCallback(Result.success(false))
            return
        }
        offGrid.joinHotspot(ssid, passphrase, safeCallback)
    }

    override fun leaveHotspot(ssid: String, callback: (Result<Unit>) -> Unit) {
        offGridManager?.leaveHotspot()
        callback(Result.success(Unit))
    }

    override fun openP2pChannel(peerId: String, callback: (Result<String>) -> Unit) {
        val safeCallback = mainCallback(callback)
        val offGrid = offGridManager
        if (offGrid == null) {
            safeCallback(Result.failure(FlutterError("NOT_READY", "Off-grid manager unavailable", null)))
            return
        }
        offGrid.openP2pChannel(peerId, safeCallback)
    }

    override fun writeP2pChannel(
        channelId: String,
        data: ByteArray,
        callback: (Result<Unit>) -> Unit,
    ) {
        val safeCallback = mainCallback(callback)
        val offGrid = offGridManager
        if (offGrid == null) {
            safeCallback(Result.failure(FlutterError("NOT_READY", "Off-grid manager unavailable", null)))
            return
        }
        offGrid.writeP2pChannel(channelId, data, safeCallback)
    }

    override fun closeP2pChannel(channelId: String, callback: (Result<Unit>) -> Unit) {
        offGridManager?.closeP2pChannel(channelId)
        callback(Result.success(Unit))
    }

    override fun startForegroundTransferService(
        title: String,
        subtitle: String,
        progress: Long,
        callback: (Result<Unit>) -> Unit,
    ) {
        appContext?.let { ctx ->
            BurnTransferForegroundService.start(ctx, title, subtitle, progress.toInt())
        }
        callback(Result.success(Unit))
    }

    override fun updateForegroundTransferProgress(
        subtitle: String,
        progress: Long,
        callback: (Result<Unit>) -> Unit,
    ) {
        appContext?.let { ctx ->
            BurnTransferForegroundService.update(ctx, subtitle, progress.toInt())
        }
        callback(Result.success(Unit))
    }

    override fun stopForegroundTransferService(callback: (Result<Unit>) -> Unit) {
        appContext?.let { ctx ->
            BurnTransferForegroundService.stop(ctx)
        }
        callback(Result.success(Unit))
    }

    override fun getLocalIpAddress(callback: (Result<String?>) -> Unit) {
        callback(Result.success(mdnsManager?.getLocalIpv4Address()))
    }

    override fun getAvailableStorageBytes(path: String, callback: (Result<Long>) -> Unit) {
        try {
            var target = File(path)
            while (!target.exists() && target.parentFile != null) {
                target = target.parentFile!!
            }
            val stat = StatFs(target.absolutePath)
            callback(Result.success(stat.availableBytes))
        } catch (e: Exception) {
            Log.w(TAG, "Unable to query StatFs for $path", e)
            callback(Result.success(-1L))
        }
    }

    override fun analyzeAudioFile(
        filePath: String,
        bucketCount: Long,
        callback: (Result<AudioAnalysisResult>) -> Unit,
    ) {
        val safeCallback = mainCallback(callback)
        studioExecutor.execute {
            try {
                val res = AudioStudioProcessor.analyzeAudioFile(
                    filePath = filePath,
                    bucketCount = bucketCount.toInt(),
                )
                safeCallback(Result.success(res))
            } catch (e: Exception) {
                Log.w(TAG, "analyzeAudioFile failed", e)
                safeCallback(Result.failure(FlutterError("AUDIO_ANALYZE_FAILED", e.message ?: "Analyze failed", null)))
            }
        }
    }

    override fun renderAudioSegment(
        request: AudioRenderSegmentRequest,
        callback: (Result<AudioRenderResult>) -> Unit,
    ) {
        val safeCallback = mainCallback(callback)
        studioExecutor.execute {
            try {
                val res = AudioStudioProcessor.renderAudioSegment(request)
                safeCallback(Result.success(res))
            } catch (e: Exception) {
                Log.w(TAG, "renderAudioSegment failed", e)
                safeCallback(Result.failure(FlutterError("AUDIO_RENDER_FAILED", e.message ?: "Render failed", null)))
            }
        }
    }

    override fun consumePendingSharedFiles(callback: (Result<List<String>>) -> Unit) {
        val drained = synchronized(pendingSharedFiles) {
            val copy = pendingSharedFiles.toList()
            pendingSharedFiles.clear()
            copy
        }
        callback(Result.success(drained))
    }

    private fun handleShareIntent(intent: Intent?, notifyFlutter: Boolean): Boolean {
        if (intent == null) return false
        val action = intent.action ?: return false
        if (action != Intent.ACTION_SEND &&
            action != Intent.ACTION_SEND_MULTIPLE &&
            action != Intent.ACTION_VIEW
        ) {
            return false
        }
        val ctx = appContext ?: return false

        val uris = mutableListOf<Uri>()
        @Suppress("DEPRECATION")
        when (action) {
            Intent.ACTION_SEND -> {
                val u = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
                } else {
                    intent.getParcelableExtra(Intent.EXTRA_STREAM)
                }
                if (u != null) uris.add(u)
            }
            Intent.ACTION_SEND_MULTIPLE -> {
                val list = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM, Uri::class.java)
                } else {
                    intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM)
                }
                if (list != null) uris.addAll(list)
            }
            Intent.ACTION_VIEW -> {
                intent.data?.let { uris.add(it) }
            }
        }

        if (uris.isEmpty()) return false
        studioExecutor.execute {
            val copied = mutableListOf<String>()
            val inboxDir = File(ctx.cacheDir, "shared_inbox").apply { mkdirs() }
            for (uri in uris) {
                copySharedUri(ctx, uri, inboxDir)?.let { copied.add(it) }
            }
            if (copied.isNotEmpty()) {
                if (notifyFlutter) {
                    postToMain { flutterApi?.onSharedFilesReceived(copied) {} }
                } else {
                    synchronized(pendingSharedFiles) {
                        pendingSharedFiles.addAll(copied)
                    }
                }
            }
        }
        return true
    }

    private fun copySharedUri(ctx: Context, uri: Uri, inboxDir: File): String? {
        return try {
            var displayName = "shared_audio_${UUID.randomUUID().toString().take(8)}"
            ctx.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
                ?.use { cursor ->
                    if (cursor.moveToFirst()) {
                        val name = cursor.getString(0)?.trim()
                        if (!name.isNullOrEmpty()) {
                            displayName = name.replace(Regex("[^a-zA-Z0-9._-]"), "_")
                        }
                    }
                }
            val dest = File(inboxDir, "${UUID.randomUUID().toString().take(6)}_$displayName")
            ctx.contentResolver.openInputStream(uri)?.use { input ->
                dest.outputStream().use { output ->
                    input.copyTo(output)
                }
            } ?: return null
            if (dest.length() > 0L) dest.absolutePath else null
        } catch (e: Exception) {
            Log.w(TAG, "Failed to copy shared URI $uri", e)
            null
        }
    }

    // -------------------------------------------------------------------------
    // Helpers
    // -------------------------------------------------------------------------

    private fun resolveDefaultDeviceName(): String {
        val model = Build.MODEL?.trim().orEmpty()
        val manufacturer = Build.MANUFACTURER?.trim().orEmpty()
        val raw = when {
            model.isEmpty() -> "BurnDrop Android"
            manufacturer.isNotEmpty() &&
                !model.startsWith(manufacturer, ignoreCase = true) &&
                !model.startsWith("Pixel", ignoreCase = true) -> "$manufacturer $model"
            else -> model
        }
        return raw.take(32)
    }

    private fun emitNativeError(code: String, message: String) {
        postToMain {
            flutterApi?.onNativeError(code, message) {}
        }
    }

    private fun <T> mainCallback(callback: (Result<T>) -> Unit): (Result<T>) -> Unit {
        val replied = java.util.concurrent.atomic.AtomicBoolean(false)
        return { result ->
            if (replied.compareAndSet(false, true)) {
                postToMain { callback(result) }
            }
        }
    }

    private fun postToMain(block: () -> Unit) {
        if (Looper.myLooper() == Looper.getMainLooper()) {
            block()
        } else {
            mainHandler.post(block)
        }
    }
}
