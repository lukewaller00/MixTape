package com.burndrop.burn_transport

import android.annotation.SuppressLint
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothGatt
import android.bluetooth.BluetoothGattCallback
import android.bluetooth.BluetoothGattCharacteristic
import android.bluetooth.BluetoothGattDescriptor
import android.bluetooth.BluetoothGattServer
import android.bluetooth.BluetoothGattServerCallback
import android.bluetooth.BluetoothGattService
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothProfile
import android.bluetooth.le.AdvertiseCallback
import android.bluetooth.le.AdvertiseData
import android.bluetooth.le.AdvertiseSettings
import android.bluetooth.le.BluetoothLeAdvertiser
import android.bluetooth.le.BluetoothLeScanner
import android.bluetooth.le.ScanCallback
import android.bluetooth.le.ScanFilter
import android.bluetooth.le.ScanResult
import android.bluetooth.le.ScanSettings
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.ParcelUuid
import android.util.Log
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.ConcurrentLinkedQueue

/**
 * Android BLE GATT peripheral (advertiser + GATT server) and central (scanner + GATT client)
 * implementing the locked BurnDrop UUIDs, 31-byte legacy-safe advertisement, binary INFO
 * characteristic, MTU 517 negotiation, and 2-byte fragmentation/reassembly.
 */
@SuppressLint("MissingPermission")
internal class BleTransportManager(
    private val context: Context,
    private val permissions: PermissionCoordinator,
    private val proximity: ProximityEngine,
    private val onPeerDiscovered: (DiscoveredPeer) -> Unit,
    private val onPeerLost: (String) -> Unit,
    private val onBleControlMessage: (peerId: String, channel: String, payload: ByteArray) -> Unit,
    private val onError: (String, String) -> Unit,
) {
    companion object {
        private const val TAG = "BurnBleTransport"
        private const val PEER_STALE_MS = 12_000L
        private const val PEER_SWEEP_INTERVAL_MS = 4_000L
    }

    private data class QueuedWrite(
        val characteristicUuid: UUID,
        val fragment: ByteArray,
    )

    private data class ServerNotifyQueue(
        val device: BluetoothDevice,
        val queue: ConcurrentLinkedQueue<QueuedWrite> = ConcurrentLinkedQueue(),
        @Volatile var notifyInFlight: Boolean = false,
    )

    private data class CentralConnection(
        val peerId: String,
        val device: BluetoothDevice,
        var gatt: BluetoothGatt? = null,
        var negotiatedMtu: Int = 23,
        var handshakeChar: BluetoothGattCharacteristic? = null,
        var controlChar: BluetoothGattCharacteristic? = null,
        var infoChar: BluetoothGattCharacteristic? = null,
        var servicesReady: Boolean = false,
        val writeQueue: ConcurrentLinkedQueue<QueuedWrite> = ConcurrentLinkedQueue(),
        @Volatile var writeInFlight: Boolean = false,
        val pendingDescriptorQueue: ConcurrentLinkedQueue<BluetoothGattDescriptor> = ConcurrentLinkedQueue(),
        var connectCallback: ((Result<Unit>) -> Unit)? = null,
    )

    private data class ScannedPeerMeta(
        val device: BluetoothDevice,
        var displayName: String,
        var os: TransportOs = TransportOs.UNKNOWN,
        var role: TransportRole = TransportRole.RECEIVE,
        var capabilitiesMask: Long = 0L,
        var sessionNonceHex: String = "",
        var lastRssi: Int = -90,
        var lastSeenMs: Long = System.currentTimeMillis(),
        var infoRead: Boolean = false,
    )

    private val mainHandler = Handler(Looper.getMainLooper())
    private val bluetoothManager: BluetoothManager? =
        context.getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager
    private val bluetoothAdapter: BluetoothAdapter?
        get() = bluetoothManager?.adapter

    private var advertiser: BluetoothLeAdvertiser? = null
    private var scanner: BluetoothLeScanner? = null
    private var gattServer: BluetoothGattServer? = null
    private var serverHandshakeChar: BluetoothGattCharacteristic? = null
    private var serverControlChar: BluetoothGattCharacteristic? = null
    private var serverInfoBytes: ByteArray = ByteArray(0)
    private var activeConfig: DiscoveryConfig? = null

    private var isAdvertising = false
    private var isScanning = false
    private var previousAdapterName: String? = null

    private val scannedPeers = ConcurrentHashMap<String, ScannedPeerMeta>()
    private val centralConnections = ConcurrentHashMap<String, CentralConnection>()
    private val serverConnectedDevices = ConcurrentHashMap<String, BluetoothDevice>()
    private val serverNotifyQueues = ConcurrentHashMap<String, ServerNotifyQueue>()
    private val serverDeviceMtus = ConcurrentHashMap<String, Int>()
    private val reassemblers = ConcurrentHashMap<String, BleMessageReassembler>()

    private val stalePeerSweeper = object : Runnable {
        override fun run() {
            if (!isScanning) return
            val now = System.currentTimeMillis()
            val expired = mutableListOf<String>()
            scannedPeers.forEach { (peerId, meta) ->
                if (now - meta.lastSeenMs > PEER_STALE_MS && !centralConnections.containsKey(peerId)) {
                    expired.add(peerId)
                }
            }
            for (peerId in expired) {
                scannedPeers.remove(peerId)
                proximity.clearPeer(peerId)
                onPeerLost(peerId)
            }
            mainHandler.postDelayed(this, PEER_SWEEP_INTERVAL_MS)
        }
    }

    fun hasBleHardware(): Boolean {
        return context.packageManager.hasSystemFeature(PackageManager.FEATURE_BLUETOOTH_LE) &&
            bluetoothAdapter != null
    }

    fun hasBleAdvertising(): Boolean {
        val adapter = bluetoothAdapter ?: return false
        return hasBleHardware() && adapter.isMultipleAdvertisementSupported
    }

    fun start(config: DiscoveryConfig) {
        activeConfig = config
        serverInfoBytes = ProtocolConstants.encodeInfoPayload(
            role = config.role,
            capabilitiesMask = config.capabilitiesMask,
            sessionNonceHex = config.sessionNonceHex,
            deviceLabel = config.deviceName,
        )

        if (!hasBleHardware()) {
            Log.i(TAG, "BLE hardware unavailable; skipping BLE discovery")
            return
        }
        val adapter = bluetoothAdapter
        if (adapter == null || !adapter.isEnabled) {
            onError("BLE_DISABLED", "Bluetooth is turned off. Enable Bluetooth or use Nearby Radar / QR.")
            return
        }

        if (permissions.isBluetoothConnectGranted()) {
            startGattServer()
        }
        if (permissions.isBluetoothAdvertiseGranted()) {
            startAdvertising(config)
        } else {
            Log.w(TAG, "BLUETOOTH_ADVERTISE not granted; skipping BLE peripheral advertising")
        }
        if (permissions.isBluetoothScanGranted()) {
            startScanning()
        } else {
            Log.w(TAG, "BLUETOOTH_SCAN not granted; skipping BLE scanning")
        }
    }

    fun stop() {
        activeConfig = null
        mainHandler.removeCallbacks(stalePeerSweeper)

        if (isScanning) {
            try {
                if (permissions.isBluetoothScanGranted()) {
                    scanner?.stopScan(scanCallback)
                }
            } catch (e: Exception) {
                Log.w(TAG, "Error stopping BLE scan", e)
            }
            isScanning = false
        }

        if (isAdvertising) {
            try {
                if (permissions.isBluetoothAdvertiseGranted()) {
                    advertiser?.stopAdvertising(advertiseCallback)
                }
            } catch (e: Exception) {
                Log.w(TAG, "Error stopping BLE advertising", e)
            }
            isAdvertising = false
        }

        centralConnections.values.forEach { conn ->
            try {
                conn.connectCallback?.invoke(
                    Result.failure(FlutterError("BLE_STOPPED", "Discovery stopped", null))
                )
                conn.connectCallback = null
                conn.gatt?.disconnect()
                conn.gatt?.close()
            } catch (_: Exception) {
            }
        }
        centralConnections.clear()

        try {
            gattServer?.close()
        } catch (_: Exception) {
        }
        gattServer = null
        serverHandshakeChar = null
        serverControlChar = null
        serverConnectedDevices.clear()
        serverNotifyQueues.clear()
        serverDeviceMtus.clear()
        scannedPeers.clear()
        reassemblers.clear()
    }

    fun connectPeer(peerId: String, callback: (Result<Unit>) -> Unit) {
        if (!permissions.isBluetoothConnectGranted()) {
            callback(Result.failure(FlutterError("PERMISSION_DENIED", "BLUETOOTH_CONNECT permission required", null)))
            return
        }
        // If remote central is already connected to our GATT server, connection is ready.
        if (serverConnectedDevices.containsKey(peerId)) {
            callback(Result.success(Unit))
            return
        }
        val existing = centralConnections[peerId]
        if (existing != null && existing.servicesReady) {
            callback(Result.success(Unit))
            return
        }

        val device = scannedPeers[peerId]?.device
            ?: try {
                bluetoothAdapter?.getRemoteDevice(peerId)
            } catch (_: Exception) {
                null
            }

        if (device == null) {
            callback(Result.failure(FlutterError("PEER_NOT_FOUND", "Unknown BLE peer $peerId", null)))
            return
        }

        val conn = CentralConnection(
            peerId = peerId,
            device = device,
            connectCallback = callback,
        )
        centralConnections[peerId] = conn

        try {
            conn.gatt = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                device.connectGatt(context, false, centralGattCallback, BluetoothDevice.TRANSPORT_LE)
            } else {
                device.connectGatt(context, false, centralGattCallback)
            }
        } catch (e: SecurityException) {
            centralConnections.remove(peerId)
            callback(Result.failure(FlutterError("PERMISSION_DENIED", e.message, null)))
        } catch (e: Exception) {
            centralConnections.remove(peerId)
            callback(Result.failure(FlutterError("BLE_CONNECT_FAILED", e.message, null)))
        }
    }

    fun disconnectPeer(peerId: String) {
        centralConnections.remove(peerId)?.let { conn ->
            try {
                conn.gatt?.disconnect()
                conn.gatt?.close()
            } catch (_: Exception) {
            }
        }
        serverConnectedDevices.remove(peerId)?.let { device ->
            try {
                gattServer?.cancelConnection(device)
            } catch (_: Exception) {
            }
        }
        serverNotifyQueues.remove(peerId)
        serverDeviceMtus.remove(peerId)
        reassemblers.remove("$peerId:handshake")
        reassemblers.remove("$peerId:control")
    }

    fun sendMessage(
        peerId: String,
        characteristicUuid: UUID,
        payload: ByteArray,
        callback: (Result<Unit>) -> Unit,
    ) {
        if (!permissions.isBluetoothConnectGranted()) {
            callback(Result.failure(FlutterError("PERMISSION_DENIED", "BLUETOOTH_CONNECT permission required", null)))
            return
        }
        if (payload.size > ProtocolConstants.MAX_REASSEMBLED_BLE_MESSAGE) {
            callback(
                Result.failure(
                    FlutterError(
                        "PAYLOAD_TOO_LARGE",
                        "BLE message exceeds ${ProtocolConstants.MAX_REASSEMBLED_BLE_MESSAGE} bytes",
                        null,
                    )
                )
            )
            return
        }

        val centralConn = centralConnections[peerId]
        if (centralConn != null && centralConn.servicesReady) {
            val attPayload = maxOf(ProtocolConstants.MIN_ATT_PAYLOAD_BYTES, centralConn.negotiatedMtu - 3)
            val fragments = ProtocolConstants.fragmentBleMessage(payload, attPayload)
            fragments.forEach { frag ->
                centralConn.writeQueue.add(QueuedWrite(characteristicUuid, frag))
            }
            drainCentralWrites(centralConn)
            callback(Result.success(Unit))
            return
        }

        val serverDevice = serverConnectedDevices[peerId]
        val server = gattServer
        val serverChar = when (characteristicUuid) {
            ProtocolConstants.CHAR_HANDSHAKE_UUID -> serverHandshakeChar
            ProtocolConstants.CHAR_CONTROL_UUID -> serverControlChar
            else -> null
        }

        if (serverDevice != null && server != null && serverChar != null) {
            val mtu = serverDeviceMtus[peerId] ?: 23
            val attPayload = maxOf(ProtocolConstants.MIN_ATT_PAYLOAD_BYTES, mtu - 3)
            val fragments = ProtocolConstants.fragmentBleMessage(payload, attPayload)
            val notifyState = serverNotifyQueues.computeIfAbsent(peerId) {
                ServerNotifyQueue(device = serverDevice)
            }
            fragments.forEach { frag ->
                notifyState.queue.add(QueuedWrite(characteristicUuid, frag))
            }
            drainServerNotifications(peerId)
            callback(Result.success(Unit))
            return
        }

        callback(Result.failure(FlutterError("NOT_CONNECTED", "BLE peer $peerId is not connected", null)))
    }

    private fun startGattServer() {
        val manager = bluetoothManager ?: return
        try {
            gattServer?.close()
            val server = manager.openGattServer(context, gattServerCallback) ?: return
            val service = BluetoothGattService(
                ProtocolConstants.SERVICE_UUID,
                BluetoothGattService.SERVICE_TYPE_PRIMARY,
            )

            val infoChar = BluetoothGattCharacteristic(
                ProtocolConstants.CHAR_INFO_UUID,
                BluetoothGattCharacteristic.PROPERTY_READ,
                BluetoothGattCharacteristic.PERMISSION_READ,
            )

            val handshakeChar = BluetoothGattCharacteristic(
                ProtocolConstants.CHAR_HANDSHAKE_UUID,
                BluetoothGattCharacteristic.PROPERTY_WRITE or
                    BluetoothGattCharacteristic.PROPERTY_WRITE_NO_RESPONSE or
                    BluetoothGattCharacteristic.PROPERTY_NOTIFY,
                BluetoothGattCharacteristic.PERMISSION_WRITE,
            ).apply {
                addDescriptor(
                    BluetoothGattDescriptor(
                        ProtocolConstants.CCCD_UUID,
                        BluetoothGattDescriptor.PERMISSION_READ or BluetoothGattDescriptor.PERMISSION_WRITE,
                    )
                )
            }

            val controlChar = BluetoothGattCharacteristic(
                ProtocolConstants.CHAR_CONTROL_UUID,
                BluetoothGattCharacteristic.PROPERTY_WRITE or
                    BluetoothGattCharacteristic.PROPERTY_WRITE_NO_RESPONSE or
                    BluetoothGattCharacteristic.PROPERTY_NOTIFY,
                BluetoothGattCharacteristic.PERMISSION_WRITE,
            ).apply {
                addDescriptor(
                    BluetoothGattDescriptor(
                        ProtocolConstants.CCCD_UUID,
                        BluetoothGattDescriptor.PERMISSION_READ or BluetoothGattDescriptor.PERMISSION_WRITE,
                    )
                )
            }

            val uwbChar = BluetoothGattCharacteristic(
                ProtocolConstants.CHAR_UWB_CONFIG_UUID,
                BluetoothGattCharacteristic.PROPERTY_READ or
                    BluetoothGattCharacteristic.PROPERTY_WRITE or
                    BluetoothGattCharacteristic.PROPERTY_NOTIFY,
                BluetoothGattCharacteristic.PERMISSION_READ or BluetoothGattCharacteristic.PERMISSION_WRITE,
            ).apply {
                addDescriptor(
                    BluetoothGattDescriptor(
                        ProtocolConstants.CCCD_UUID,
                        BluetoothGattDescriptor.PERMISSION_READ or BluetoothGattDescriptor.PERMISSION_WRITE,
                    )
                )
            }

            service.addCharacteristic(infoChar)
            service.addCharacteristic(handshakeChar)
            service.addCharacteristic(controlChar)
            service.addCharacteristic(uwbChar)

            server.addService(service)
            gattServer = server
            serverHandshakeChar = handshakeChar
            serverControlChar = controlChar
        } catch (e: SecurityException) {
            Log.w(TAG, "Cannot open BLE GATT server: ${e.message}")
        } catch (e: Exception) {
            Log.w(TAG, "Failed to start BLE GATT server", e)
        }
    }

    private fun startAdvertising(config: DiscoveryConfig) {
        val adapter = bluetoothAdapter ?: return
        val bleAdvertiser = adapter.bluetoothLeAdvertiser
        if (bleAdvertiser == null) {
            Log.i(TAG, "Device does not support BLE advertising; central scanning remains active")
            return
        }
        advertiser = bleAdvertiser

        val settings = AdvertiseSettings.Builder()
            .setAdvertiseMode(AdvertiseSettings.ADVERTISE_MODE_LOW_LATENCY)
            .setTxPowerLevel(AdvertiseSettings.ADVERTISE_TX_POWER_HIGH)
            .setConnectable(true)
            .build()

        // 31-byte legacy-safe primary advertisement: Flags (3B) + 128-bit Service UUID (18B) = 21B.
        // Do NOT put device name in primary adv (device Bluetooth name can exceed 9 bytes and cause
        // ADVERTISE_FAILED_DATA_TOO_LARGE); keep short name in scan response if needed.
        val advData = AdvertiseData.Builder()
            .setIncludeDeviceName(false)
            .setIncludeTxPowerLevel(false)
            .addServiceUuid(ParcelUuid(ProtocolConstants.SERVICE_UUID))
            .build()

        val scanResponse = AdvertiseData.Builder()
            .setIncludeDeviceName(false)
            .setIncludeTxPowerLevel(true)
            .build()

        try {
            bleAdvertiser.startAdvertising(settings, advData, scanResponse, advertiseCallback)
            isAdvertising = true
        } catch (e: SecurityException) {
            Log.w(TAG, "SecurityException starting BLE advertising", e)
        } catch (e: Exception) {
            Log.w(TAG, "Failed to start BLE advertising", e)
        }
    }

    private fun startScanning() {
        val bleScanner = bluetoothAdapter?.bluetoothLeScanner ?: return
        scanner = bleScanner

        val filter = ScanFilter.Builder()
            .setServiceUuid(ParcelUuid(ProtocolConstants.SERVICE_UUID))
            .build()

        val settings = ScanSettings.Builder()
            .setScanMode(ScanSettings.SCAN_MODE_LOW_LATENCY)
            .build()

        try {
            bleScanner.startScan(listOf(filter), settings, scanCallback)
            isScanning = true
            mainHandler.removeCallbacks(stalePeerSweeper)
            mainHandler.postDelayed(stalePeerSweeper, PEER_SWEEP_INTERVAL_MS)
        } catch (e: SecurityException) {
            Log.w(TAG, "SecurityException starting BLE scan", e)
        } catch (e: Exception) {
            Log.w(TAG, "Failed to start BLE scan", e)
        }
    }

    private val advertiseCallback = object : AdvertiseCallback() {
        override fun onStartSuccess(settingsInEffect: AdvertiseSettings) {
            Log.d(TAG, "BLE advertising active for ${ProtocolConstants.SERVICE_UUID}")
        }

        override fun onStartFailure(errorCode: Int) {
            isAdvertising = false
            Log.w(TAG, "BLE advertising failed with code=$errorCode")
            onError("BLE_ADVERTISE_FAILED", "BLE advertising failed (code $errorCode)")
        }
    }

    private val scanCallback = object : ScanCallback() {
        override fun onScanResult(callbackType: Int, result: ScanResult) {
            handleScanResult(result)
        }

        override fun onBatchScanResults(results: MutableList<ScanResult>) {
            results.forEach { handleScanResult(it) }
        }

        override fun onScanFailed(errorCode: Int) {
            isScanning = false
            Log.w(TAG, "BLE scan failed with code=$errorCode")
            onError("BLE_SCAN_FAILED", "BLE scan failed (code $errorCode)")
        }
    }

    private fun handleScanResult(result: ScanResult) {
        val device = result.device ?: return
        val peerId = device.address ?: return
        val rssi = result.rssi
        val advName = result.scanRecord?.deviceName?.takeIf { it.isNotBlank() }

        proximity.recordBleRssi(peerId, rssi)

        val existing = scannedPeers[peerId]
        val now = System.currentTimeMillis()
        if (existing != null) {
            existing.lastRssi = rssi
            existing.lastSeenMs = now
            if (!existing.infoRead && advName != null) {
                existing.displayName = advName
            }
            emitDiscoveredPeer(peerId, existing)
            return
        }

        val fallbackRole = if (activeConfig?.role == TransportRole.SEND) {
            TransportRole.RECEIVE
        } else {
            TransportRole.SEND
        }
        val meta = ScannedPeerMeta(
            device = device,
            displayName = advName ?: "Nearby BurnDrop",
            role = fallbackRole,
            lastRssi = rssi,
            lastSeenMs = now,
        )
        scannedPeers[peerId] = meta
        emitDiscoveredPeer(peerId, meta)
    }

    private fun emitDiscoveredPeer(peerId: String, meta: ScannedPeerMeta) {
        onPeerDiscovered(
            DiscoveredPeer(
                peerId = peerId,
                displayName = meta.displayName,
                os = meta.os,
                role = meta.role,
                capabilitiesMask = meta.capabilitiesMask,
                sessionId = null,
                sessionNonceHex = meta.sessionNonceHex,
                transportHint = TransportHint.BLE,
                rssi = meta.lastRssi.toLong(),
                distanceMeters = null,
                lanHost = null,
                lanPort = null,
            )
        )
    }

    private val gattServerCallback = object : BluetoothGattServerCallback() {
        override fun onConnectionStateChange(device: BluetoothDevice, status: Int, newState: Int) {
            val peerId = device.address ?: return
            if (newState == BluetoothProfile.STATE_CONNECTED) {
                serverConnectedDevices[peerId] = device
                serverNotifyQueues.computeIfAbsent(peerId) { ServerNotifyQueue(device = device) }
            } else if (newState == BluetoothProfile.STATE_DISCONNECTED) {
                serverConnectedDevices.remove(peerId)
                serverNotifyQueues.remove(peerId)
                serverDeviceMtus.remove(peerId)
                reassemblers.remove("$peerId:handshake")
                reassemblers.remove("$peerId:control")
            }
        }

        override fun onNotificationSent(device: BluetoothDevice, status: Int) {
            val peerId = device.address ?: return
            val notifyState = serverNotifyQueues[peerId] ?: return
            synchronized(notifyState) {
                notifyState.notifyInFlight = false
            }
            if (status != BluetoothGatt.GATT_SUCCESS) {
                Log.w(TAG, "BLE server notification completed with status=$status for $peerId")
            }
            drainServerNotifications(peerId)
        }

        override fun onMtuChanged(device: BluetoothDevice, mtu: Int) {
            device.address?.let { serverDeviceMtus[it] = mtu }
        }

        override fun onCharacteristicReadRequest(
            device: BluetoothDevice,
            requestId: Int,
            offset: Int,
            characteristic: BluetoothGattCharacteristic,
        ) {
            val server = gattServer ?: return
            if (characteristic.uuid == ProtocolConstants.CHAR_INFO_UUID) {
                val slice = if (offset >= serverInfoBytes.size) {
                    ByteArray(0)
                } else {
                    serverInfoBytes.copyOfRange(offset, serverInfoBytes.size)
                }
                server.sendResponse(device, requestId, BluetoothGatt.GATT_SUCCESS, offset, slice)
            } else {
                server.sendResponse(device, requestId, BluetoothGatt.GATT_SUCCESS, offset, ByteArray(0))
            }
        }

        override fun onDescriptorWriteRequest(
            device: BluetoothDevice,
            requestId: Int,
            descriptor: BluetoothGattDescriptor,
            preparedWrite: Boolean,
            responseNeeded: Boolean,
            offset: Int,
            value: ByteArray?,
        ) {
            if (responseNeeded) {
                gattServer?.sendResponse(device, requestId, BluetoothGatt.GATT_SUCCESS, offset, value)
            }
        }

        override fun onCharacteristicWriteRequest(
            device: BluetoothDevice,
            requestId: Int,
            characteristic: BluetoothGattCharacteristic,
            preparedWrite: Boolean,
            responseNeeded: Boolean,
            offset: Int,
            value: ByteArray?,
        ) {
            if (responseNeeded) {
                gattServer?.sendResponse(device, requestId, BluetoothGatt.GATT_SUCCESS, offset, null)
            }
            val peerId = device.address ?: return
            val bytes = value ?: return
            handleIncomingFragment(peerId, characteristic.uuid, bytes)
        }
    }

    private val centralGattCallback = object : BluetoothGattCallback() {
        override fun onConnectionStateChange(gatt: BluetoothGatt, status: Int, newState: Int) {
            val peerId = gatt.device?.address ?: return
            val conn = centralConnections[peerId] ?: return
            if (status == BluetoothGatt.GATT_SUCCESS && newState == BluetoothProfile.STATE_CONNECTED) {
                if (!gatt.requestMtu(ProtocolConstants.DEFAULT_REQUESTED_MTU)) {
                    gatt.discoverServices()
                }
            } else if (newState == BluetoothProfile.STATE_DISCONNECTED || status != BluetoothGatt.GATT_SUCCESS) {
                centralConnections.remove(peerId)
                conn.connectCallback?.invoke(
                    Result.failure(FlutterError("BLE_DISCONNECTED", "GATT disconnected (status=$status)", null))
                )
                conn.connectCallback = null
                try {
                    gatt.close()
                } catch (_: Exception) {
                }
            }
        }

        override fun onMtuChanged(gatt: BluetoothGatt, mtu: Int, status: Int) {
            val peerId = gatt.device?.address ?: return
            centralConnections[peerId]?.negotiatedMtu =
                if (status == BluetoothGatt.GATT_SUCCESS && mtu >= 23) mtu else 23
            gatt.discoverServices()
        }

        override fun onServicesDiscovered(gatt: BluetoothGatt, status: Int) {
            val peerId = gatt.device?.address ?: return
            val conn = centralConnections[peerId] ?: return
            if (status != BluetoothGatt.GATT_SUCCESS) {
                conn.connectCallback?.invoke(
                    Result.failure(FlutterError("BLE_DISCOVERY_FAILED", "Service discovery failed ($status)", null))
                )
                conn.connectCallback = null
                return
            }

            val service = gatt.getService(ProtocolConstants.SERVICE_UUID)
            if (service == null) {
                conn.connectCallback?.invoke(
                    Result.failure(FlutterError("BLE_SERVICE_MISSING", "BurnDrop GATT service not found", null))
                )
                conn.connectCallback = null
                return
            }

            conn.infoChar = service.getCharacteristic(ProtocolConstants.CHAR_INFO_UUID)
            conn.handshakeChar = service.getCharacteristic(ProtocolConstants.CHAR_HANDSHAKE_UUID)
            conn.controlChar = service.getCharacteristic(ProtocolConstants.CHAR_CONTROL_UUID)

            // Queue CCCD subscriptions for HANDSHAKE and CONTROL.
            listOfNotNull(conn.handshakeChar, conn.controlChar).forEach { char ->
                gatt.setCharacteristicNotification(char, true)
                char.getDescriptor(ProtocolConstants.CCCD_UUID)?.let { desc ->
                    conn.pendingDescriptorQueue.add(desc)
                }
            }

            val infoChar = conn.infoChar
            if (infoChar != null) {
                val readStarted = try {
                    gatt.readCharacteristic(infoChar)
                } catch (e: Exception) {
                    Log.w(TAG, "readCharacteristic(INFO) threw for $peerId", e)
                    false
                }
                if (!readStarted) {
                    Log.w(TAG, "readCharacteristic(INFO) returned false for $peerId; advancing to CCCD")
                    writeNextDescriptorOrFinishConnect(gatt, conn)
                }
            } else {
                writeNextDescriptorOrFinishConnect(gatt, conn)
            }
        }

        override fun onCharacteristicRead(
            gatt: BluetoothGatt,
            characteristic: BluetoothGattCharacteristic,
            value: ByteArray,
            status: Int,
        ) {
            handleInfoReadResult(gatt, characteristic.uuid, value, status)
        }

        @Deprecated("Deprecated in API 33")
        override fun onCharacteristicRead(
            gatt: BluetoothGatt,
            characteristic: BluetoothGattCharacteristic,
            status: Int,
        ) {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) {
                @Suppress("DEPRECATION")
                handleInfoReadResult(gatt, characteristic.uuid, characteristic.value ?: ByteArray(0), status)
            }
        }

        override fun onDescriptorWrite(
            gatt: BluetoothGatt,
            descriptor: BluetoothGattDescriptor,
            status: Int,
        ) {
            val peerId = gatt.device?.address ?: return
            val conn = centralConnections[peerId] ?: return
            writeNextDescriptorOrFinishConnect(gatt, conn)
        }

        override fun onCharacteristicWrite(
            gatt: BluetoothGatt,
            characteristic: BluetoothGattCharacteristic,
            status: Int,
        ) {
            val peerId = gatt.device?.address ?: return
            val conn = centralConnections[peerId] ?: return
            conn.writeInFlight = false
            drainCentralWrites(conn)
        }

        override fun onCharacteristicChanged(
            gatt: BluetoothGatt,
            characteristic: BluetoothGattCharacteristic,
            value: ByteArray,
        ) {
            val peerId = gatt.device?.address ?: return
            handleIncomingFragment(peerId, characteristic.uuid, value)
        }

        @Deprecated("Deprecated in API 33")
        override fun onCharacteristicChanged(
            gatt: BluetoothGatt,
            characteristic: BluetoothGattCharacteristic,
        ) {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) {
                val peerId = gatt.device?.address ?: return
                @Suppress("DEPRECATION")
                val bytes = characteristic.value ?: return
                handleIncomingFragment(peerId, characteristic.uuid, bytes)
            }
        }
    }

    private fun handleInfoReadResult(
        gatt: BluetoothGatt,
        uuid: UUID,
        value: ByteArray,
        status: Int,
    ) {
        val peerId = gatt.device?.address ?: return
        val conn = centralConnections[peerId] ?: return
        if (uuid == ProtocolConstants.CHAR_INFO_UUID && status == BluetoothGatt.GATT_SUCCESS) {
            ProtocolConstants.decodeInfoPayload(value)?.let { info ->
                val meta = scannedPeers.computeIfAbsent(peerId) {
                    ScannedPeerMeta(device = gatt.device, displayName = info.deviceLabel)
                }
                meta.displayName = info.deviceLabel
                meta.os = info.os
                meta.role = info.role
                meta.capabilitiesMask = info.capabilitiesMask
                meta.sessionNonceHex = info.sessionNonceHex
                meta.infoRead = true
                meta.lastSeenMs = System.currentTimeMillis()
                emitDiscoveredPeer(peerId, meta)
            }
        }
        writeNextDescriptorOrFinishConnect(gatt, conn)
    }

    private fun writeNextDescriptorOrFinishConnect(gatt: BluetoothGatt, conn: CentralConnection) {
        while (true) {
            val next = conn.pendingDescriptorQueue.poll()
            if (next == null) {
                conn.servicesReady = true
                conn.connectCallback?.invoke(Result.success(Unit))
                conn.connectCallback = null
                drainCentralWrites(conn)
                return
            }
            val started = try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    gatt.writeDescriptor(
                        next,
                        BluetoothGattDescriptor.ENABLE_NOTIFICATION_VALUE,
                    ) == BluetoothGatt.GATT_SUCCESS
                } else {
                    @Suppress("DEPRECATION")
                    next.value = BluetoothGattDescriptor.ENABLE_NOTIFICATION_VALUE
                    @Suppress("DEPRECATION")
                    gatt.writeDescriptor(next)
                }
            } catch (e: Exception) {
                Log.w(TAG, "writeDescriptor threw for ${conn.peerId}", e)
                false
            }
            if (started) {
                return
            }
            Log.w(TAG, "writeDescriptor failed synchronously for ${conn.peerId}; skipping to next descriptor")
        }
    }

    private fun drainServerNotifications(peerId: String) {
        val server = gattServer ?: return
        val notifyState = serverNotifyQueues[peerId] ?: return
        synchronized(notifyState) {
            while (!notifyState.notifyInFlight) {
                val next = notifyState.queue.poll() ?: return
                val serverChar = when (next.characteristicUuid) {
                    ProtocolConstants.CHAR_HANDSHAKE_UUID -> serverHandshakeChar
                    ProtocolConstants.CHAR_CONTROL_UUID -> serverControlChar
                    else -> null
                } ?: continue

                notifyState.notifyInFlight = true
                val started = try {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                        server.notifyCharacteristicChanged(
                            notifyState.device,
                            serverChar,
                            false,
                            next.fragment,
                        ) == BluetoothGatt.GATT_SUCCESS
                    } else {
                        @Suppress("DEPRECATION")
                        serverChar.value = next.fragment
                        @Suppress("DEPRECATION")
                        server.notifyCharacteristicChanged(notifyState.device, serverChar, false)
                    }
                } catch (e: Exception) {
                    Log.w(TAG, "BLE server notify failed for $peerId", e)
                    false
                }
                if (started) {
                    return
                }
                notifyState.notifyInFlight = false
                onError("BLE_NOTIFY_FAILED", "Failed sending BLE notification fragment to $peerId")
            }
        }
    }

    private fun drainCentralWrites(conn: CentralConnection) {
        val gatt = conn.gatt ?: return
        if (!conn.servicesReady) return
        synchronized(conn) {
            while (!conn.writeInFlight) {
                val next = conn.writeQueue.poll() ?: return
                val char = when (next.characteristicUuid) {
                    ProtocolConstants.CHAR_HANDSHAKE_UUID -> conn.handshakeChar
                    ProtocolConstants.CHAR_CONTROL_UUID -> conn.controlChar
                    else -> null
                } ?: continue

                conn.writeInFlight = true
                val started = try {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                        gatt.writeCharacteristic(
                            char,
                            next.fragment,
                            BluetoothGattCharacteristic.WRITE_TYPE_DEFAULT,
                        ) == BluetoothGatt.GATT_SUCCESS
                    } else {
                        @Suppress("DEPRECATION")
                        char.writeType = BluetoothGattCharacteristic.WRITE_TYPE_DEFAULT
                        @Suppress("DEPRECATION")
                        char.value = next.fragment
                        @Suppress("DEPRECATION")
                        gatt.writeCharacteristic(char)
                    }
                } catch (e: Exception) {
                    Log.w(TAG, "BLE write failed for ${conn.peerId}", e)
                    false
                }
                if (started) {
                    return
                }
                conn.writeInFlight = false
                onError("BLE_WRITE_FAILED", "Failed sending BLE write fragment to ${conn.peerId}")
            }
        }
    }

    private fun handleIncomingFragment(peerId: String, characteristicUuid: UUID, packet: ByteArray) {
        val keySuffix = when (characteristicUuid) {
            ProtocolConstants.CHAR_HANDSHAKE_UUID -> "handshake"
            ProtocolConstants.CHAR_CONTROL_UUID -> "control"
            else -> return
        }
        val reassembler = reassemblers.computeIfAbsent("$peerId:$keySuffix") { BleMessageReassembler() }
        when (val result = reassembler.feed(packet)) {
            is BleMessageReassembler.Result.Incomplete -> Unit
            is BleMessageReassembler.Result.Complete -> {
                val channel = if (characteristicUuid == ProtocolConstants.CHAR_HANDSHAKE_UUID) {
                    "handshake"
                } else {
                    "control"
                }
                onBleControlMessage(peerId, channel, result.payload)
            }
            is BleMessageReassembler.Result.Error -> {
                onError("BLE_REASSEMBLY_ERROR", result.reason)
            }
        }
    }
}
