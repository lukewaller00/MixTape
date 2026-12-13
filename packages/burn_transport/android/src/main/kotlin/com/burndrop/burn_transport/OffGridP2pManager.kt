package com.burndrop.burn_transport

import android.annotation.SuppressLint
import android.content.Context
import android.content.pm.PackageManager
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.net.wifi.WifiManager
import android.net.wifi.WifiNetworkSpecifier
import android.net.wifi.aware.WifiAwareManager
import android.net.wifi.p2p.WifiP2pGroup
import android.net.wifi.p2p.WifiP2pManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Log
import com.google.android.gms.common.ConnectionResult
import com.google.android.gms.common.GoogleApiAvailability
import com.google.android.gms.nearby.Nearby
import com.google.android.gms.nearby.connection.AdvertisingOptions
import com.google.android.gms.nearby.connection.ConnectionInfo
import com.google.android.gms.nearby.connection.ConnectionLifecycleCallback
import com.google.android.gms.nearby.connection.ConnectionResolution
import com.google.android.gms.nearby.connection.ConnectionsClient
import com.google.android.gms.nearby.connection.ConnectionsStatusCodes
import com.google.android.gms.nearby.connection.DiscoveredEndpointInfo
import com.google.android.gms.nearby.connection.DiscoveryOptions
import com.google.android.gms.nearby.connection.EndpointDiscoveryCallback
import com.google.android.gms.nearby.connection.Payload
import com.google.android.gms.nearby.connection.PayloadCallback
import com.google.android.gms.nearby.connection.PayloadTransferUpdate
import com.google.android.gms.nearby.connection.Strategy
import java.io.PipedInputStream
import java.io.PipedOutputStream
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.RejectedExecutionException
import java.util.concurrent.atomic.AtomicBoolean

/**
 * Off-grid Wi-Fi & P2P transport coordinator for Android (Google Pixel):
 * 1. `LocalOnlyHotspot` with automatic `WifiP2pManager.createGroup()` SoftAP fallback
 *    (primary universal off-grid bridge for Android <-> iOS).
 * 2. `WifiNetworkSpecifier` hotspot join/leave on Android 10+ (API 29+).
 * 3. `WifiAwareManager` NAN capability probing.
 * 4. Google Play Services Nearby Connections (`P2P_POINT_TO_POINT`) exposed via the
 *    Pigeon backpressure byte-pipe (`openP2pChannel` / `writeP2pChannel` / `closeP2pChannel`).
 */
@SuppressLint("MissingPermission")
internal class OffGridP2pManager(
    private val context: Context,
    private val permissions: PermissionCoordinator,
    private val mdns: MdnsDiscoveryManager,
    private val onPeerDiscovered: (DiscoveredPeer) -> Unit,
    private val onPeerLost: (String) -> Unit,
    private val onP2pChannelOpened: (channelId: String, peerId: String) -> Unit,
    private val onP2pChannelData: (channelId: String, data: ByteArray) -> Unit,
    private val onP2pChannelClosed: (channelId: String, reason: String?) -> Unit,
    private val onLinkStateChanged: (state: String, detail: String?) -> Unit,
    private val onError: (code: String, message: String) -> Unit,
) {
    companion object {
        private const val TAG = "BurnOffGridP2p"
        private const val DEFAULT_HOTSPOT_IP = "192.168.43.1"
        private const val DEFAULT_P2P_GO_IP = "192.168.49.1"
        private const val STREAM_PIPE_BUFFER_BYTES = 131_072
        private const val STREAM_READ_BUFFER_BYTES = 32_768
    }

    private data class ActivePipeChannel(
        val channelId: String,
        val endpointId: String,
        val outgoingOutput: PipedOutputStream,
        val outgoingInput: PipedInputStream,
        val writerExecutor: ExecutorService,
        val closed: AtomicBoolean = AtomicBoolean(false),
    )

    private val mainHandler = Handler(Looper.getMainLooper())
    private val readExecutor = Executors.newCachedThreadPool()

    private val wifiManager: WifiManager? =
        context.applicationContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager
    private val connectivityManager: ConnectivityManager? =
        context.applicationContext.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
    private val wifiP2pManager: WifiP2pManager? =
        context.applicationContext.getSystemService(Context.WIFI_P2P_SERVICE) as? WifiP2pManager
    private var wifiP2pChannel: WifiP2pManager.Channel? = null

    private var hotspotReservation: WifiManager.LocalOnlyHotspotReservation? = null
    private var p2pGroupActive: Boolean = false
    private var activeHotspotNetworkCallback: ConnectivityManager.NetworkCallback? = null

    // Nearby Connections (Android <-> Android off-grid byte-pipe)
    private var nearbyClient: ConnectionsClient? = null
    private var nearbyActive = false
    private val nearbyDiscoveredEndpoints = ConcurrentHashMap<String, String>() // endpointId -> peerId
    private val peerIdToEndpoint = ConcurrentHashMap<String, String>()          // peerId -> endpointId
    private val connectedEndpoints = ConcurrentHashMap<String, Boolean>()
    private val pendingOpenCallbacks = ConcurrentHashMap<String, (Result<String>) -> Unit>()
    private val activeChannels = ConcurrentHashMap<String, ActivePipeChannel>()
    private val endpointToChannelId = ConcurrentHashMap<String, String>()
    private var activeDiscoveryConfig: DiscoveryConfig? = null

    fun hasWifiDirect(): Boolean {
        return context.packageManager.hasSystemFeature(PackageManager.FEATURE_WIFI_DIRECT) &&
            wifiP2pManager != null
    }

    fun hasLocalOnlyHotspot(): Boolean {
        return Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            context.packageManager.hasSystemFeature(PackageManager.FEATURE_WIFI) &&
            wifiManager != null
    }

    fun hasWifiAware(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return false
        if (!context.packageManager.hasSystemFeature(PackageManager.FEATURE_WIFI_AWARE)) return false
        val awareManager =
            context.applicationContext.getSystemService(Context.WIFI_AWARE_SERVICE) as? WifiAwareManager
        return awareManager?.isAvailable == true
    }

    fun hasNearbyConnections(): Boolean {
        return try {
            GoogleApiAvailability.getInstance()
                .isGooglePlayServicesAvailable(context) == ConnectionResult.SUCCESS
        } catch (_: Throwable) {
            false
        }
    }

    // -------------------------------------------------------------------------
    // LocalOnlyHotspot + WifiP2pManager SoftAP fallback
    // -------------------------------------------------------------------------

    fun startLocalHotspot(portHint: Long, callback: (Result<HotspotCredentials>) -> Unit) {
        stopLocalHotspot()

        if (!hasLocalOnlyHotspot()) {
            startWifiP2pSoftApFallback(portHint, callback)
            return
        }

        if (!permissions.isNearbyWifiGranted() && !permissions.isLocationGranted()) {
            callback(
                Result.failure(
                    FlutterError(
                        "PERMISSION_DENIED",
                        "Grant Nearby Wi-Fi Devices (or Location on Android <= 12) to start an off-grid hotspot.",
                        null,
                    )
                )
            )
            return
        }

        val wm = wifiManager
        if (wm == null) {
            startWifiP2pSoftApFallback(portHint, callback)
            return
        }

        val completed = AtomicBoolean(false)
        try {
            wm.startLocalOnlyHotspot(
                object : WifiManager.LocalOnlyHotspotCallback() {
                    override fun onStarted(reservation: WifiManager.LocalOnlyHotspotReservation) {
                        hotspotReservation = reservation
                        val creds = extractHotspotCredentials(reservation, portHint)
                        if (creds != null && completed.compareAndSet(false, true)) {
                            onLinkStateChanged("hotspot_started", creds.ssid)
                            callback(Result.success(creds))
                        } else if (completed.compareAndSet(false, true)) {
                            stopLocalHotspot()
                            startWifiP2pSoftApFallback(portHint, callback)
                        }
                    }

                    override fun onStopped() {
                        hotspotReservation = null
                        onLinkStateChanged("hotspot_stopped", null)
                    }

                    override fun onFailed(reason: Int) {
                        Log.w(TAG, "LocalOnlyHotspot failed (reason=$reason); trying WifiP2p SoftAP fallback")
                        if (completed.compareAndSet(false, true)) {
                            startWifiP2pSoftApFallback(portHint, callback)
                        }
                    }
                },
                mainHandler,
            )
        } catch (e: SecurityException) {
            Log.w(TAG, "LocalOnlyHotspot SecurityException; trying WifiP2p SoftAP fallback", e)
            if (completed.compareAndSet(false, true)) {
                startWifiP2pSoftApFallback(portHint, callback)
            }
        } catch (e: Exception) {
            Log.w(TAG, "LocalOnlyHotspot exception; trying WifiP2p SoftAP fallback", e)
            if (completed.compareAndSet(false, true)) {
                startWifiP2pSoftApFallback(portHint, callback)
            }
        }
    }

    private fun extractHotspotCredentials(
        reservation: WifiManager.LocalOnlyHotspotReservation,
        portHint: Long,
    ): HotspotCredentials? {
        var ssid: String? = null
        var passphrase: String? = null

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            val softApConfig = reservation.softApConfiguration
            passphrase = softApConfig.passphrase
            ssid = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                softApConfig.wifiSsid?.bytes?.toString(Charsets.UTF_8)
            } else {
                @Suppress("DEPRECATION")
                softApConfig.ssid
            }
        } else {
            @Suppress("DEPRECATION")
            val wifiConfig = reservation.wifiConfiguration
            @Suppress("DEPRECATION")
            ssid = wifiConfig?.SSID
            @Suppress("DEPRECATION")
            passphrase = wifiConfig?.preSharedKey
        }

        val cleanSsid = ssid?.trim('"')?.takeIf { it.isNotBlank() } ?: return null
        val cleanPass = passphrase?.takeIf { it.isNotBlank() } ?: return null
        val hostIp = mdns.getLocalIpv4Address() ?: DEFAULT_HOTSPOT_IP

        return HotspotCredentials(
            ssid = cleanSsid,
            passphrase = cleanPass,
            hostIp = hostIp,
            portHint = portHint,
            isWifiDirectFallback = false,
        )
    }

    private fun startWifiP2pSoftApFallback(
        portHint: Long,
        callback: (Result<HotspotCredentials>) -> Unit,
    ) {
        val manager = wifiP2pManager
        if (manager == null || !hasWifiDirect()) {
            callback(
                Result.failure(
                    FlutterError(
                        "HOTSPOT_UNAVAILABLE",
                        "Neither LocalOnlyHotspot nor Wi-Fi Direct SoftAP is available on this device.",
                        null,
                    )
                )
            )
            return
        }

        try {
            val channel = wifiP2pChannel ?: manager.initialize(context, Looper.getMainLooper(), null)
                .also { wifiP2pChannel = it }

            manager.createGroup(
                channel,
                object : WifiP2pManager.ActionListener {
                    override fun onSuccess() {
                        p2pGroupActive = true
                        // Group credentials may take a brief moment to populate.
                        requestP2pGroupInfoWithRetry(manager, channel, portHint, attemptsLeft = 5, callback = callback)
                    }

                    override fun onFailure(reason: Int) {
                        callback(
                            Result.failure(
                                FlutterError(
                                    "HOTSPOT_FAILED",
                                    "LocalOnlyHotspot and WifiP2p createGroup both failed (reason=$reason).",
                                    null,
                                )
                            )
                        )
                    }
                },
            )
        } catch (e: SecurityException) {
            callback(
                Result.failure(
                    FlutterError(
                        "PERMISSION_DENIED",
                        "Nearby Wi-Fi / Location permission denied for Wi-Fi Direct SoftAP.",
                        null,
                    )
                )
            )
        } catch (e: Exception) {
            callback(
                Result.failure(
                    FlutterError("HOTSPOT_FAILED", e.message ?: "Failed creating Wi-Fi Direct SoftAP", null)
                )
            )
        }
    }

    private fun requestP2pGroupInfoWithRetry(
        manager: WifiP2pManager,
        channel: WifiP2pManager.Channel,
        portHint: Long,
        attemptsLeft: Int,
        callback: (Result<HotspotCredentials>) -> Unit,
    ) {
        try {
            manager.requestGroupInfo(channel) { group: WifiP2pGroup? ->
                val ssid = group?.networkName?.takeIf { it.isNotBlank() }
                val pass = group?.passphrase?.takeIf { it.isNotBlank() }
                if (ssid != null && pass != null) {
                    val ip = mdns.getLocalIpv4Address() ?: DEFAULT_P2P_GO_IP
                    onLinkStateChanged("wifi_direct_softap_started", ssid)
                    callback(
                        Result.success(
                            HotspotCredentials(
                                ssid = ssid,
                                passphrase = pass,
                                hostIp = ip,
                                portHint = portHint,
                                isWifiDirectFallback = true,
                            )
                        )
                    )
                } else if (attemptsLeft > 0) {
                    mainHandler.postDelayed(
                        { requestP2pGroupInfoWithRetry(manager, channel, portHint, attemptsLeft - 1, callback) },
                        350L,
                    )
                } else {
                    stopLocalHotspot()
                    callback(
                        Result.failure(
                            FlutterError("HOTSPOT_TIMEOUT", "Timed out waiting for Wi-Fi Direct group credentials.", null)
                        )
                    )
                }
            }
        } catch (e: Exception) {
            callback(Result.failure(FlutterError("HOTSPOT_FAILED", e.message, null)))
        }
    }

    fun stopLocalHotspot() {
        try {
            hotspotReservation?.close()
        } catch (_: Exception) {
        }
        hotspotReservation = null

        if (p2pGroupActive) {
            val manager = wifiP2pManager
            val channel = wifiP2pChannel
            if (manager != null && channel != null) {
                try {
                    manager.removeGroup(channel, null)
                } catch (_: Exception) {
                }
            }
            p2pGroupActive = false
        }
    }

    fun joinHotspot(ssid: String, passphrase: String, callback: (Result<Boolean>) -> Unit) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            callback(Result.success(false))
            return
        }
        val cm = connectivityManager
        if (cm == null) {
            callback(Result.success(false))
            return
        }
        leaveHotspot()

        val completed = AtomicBoolean(false)
        try {
            val specifier = WifiNetworkSpecifier.Builder()
                .setSsid(ssid)
                .setWpa2Passphrase(passphrase)
                .build()

            val request = NetworkRequest.Builder()
                .addTransportType(NetworkCapabilities.TRANSPORT_WIFI)
                .removeCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
                .setNetworkSpecifier(specifier)
                .build()

            val networkCallback = object : ConnectivityManager.NetworkCallback() {
                override fun onAvailable(network: Network) {
                    try {
                        cm.bindProcessToNetwork(network)
                    } catch (_: Exception) {
                    }
                    onLinkStateChanged("hotspot_joined", ssid)
                    if (completed.compareAndSet(false, true)) {
                        callback(Result.success(true))
                    }
                }

                override fun onUnavailable() {
                    if (completed.compareAndSet(false, true)) {
                        callback(Result.success(false))
                    }
                }

                override fun onLost(network: Network) {
                    try {
                        cm.bindProcessToNetwork(null)
                    } catch (_: Exception) {
                    }
                    onLinkStateChanged("hotspot_lost", ssid)
                }
            }
            activeHotspotNetworkCallback = networkCallback
            cm.requestNetwork(request, networkCallback, 25_000)
        } catch (e: Exception) {
            Log.w(TAG, "joinHotspot failed", e)
            if (completed.compareAndSet(false, true)) {
                callback(Result.success(false))
            }
        }
    }

    fun leaveHotspot() {
        val cm = connectivityManager ?: return
        activeHotspotNetworkCallback?.let { cb ->
            try {
                cm.bindProcessToNetwork(null)
                cm.unregisterNetworkCallback(cb)
            } catch (_: Exception) {
            }
        }
        activeHotspotNetworkCallback = null
    }

    // -------------------------------------------------------------------------
    // Nearby Connections (`P2P_POINT_TO_POINT`) byte-pipe for Android <-> Android
    // -------------------------------------------------------------------------

    fun startNearbyDiscovery(config: DiscoveryConfig) {
        activeDiscoveryConfig = config
        if (!hasNearbyConnections()) return
        if (!permissions.isBluetoothGranted() && !permissions.isNearbyWifiGranted()) return

        try {
            val client = nearbyClient ?: Nearby.getConnectionsClient(context).also { nearbyClient = it }
            val endpointName = "${config.sessionNonceHex.lowercase().take(8)}|${config.role.raw}|${config.deviceName.take(24)}"

            val advOptions = AdvertisingOptions.Builder()
                .setStrategy(Strategy.P2P_POINT_TO_POINT)
                .build()
            client.startAdvertising(
                endpointName,
                ProtocolConstants.NEARBY_SERVICE_ID,
                connectionLifecycleCallback,
                advOptions,
            ).addOnFailureListener { err ->
                Log.w(TAG, "Nearby advertising unavailable: ${err.message}")
            }

            val discOptions = DiscoveryOptions.Builder()
                .setStrategy(Strategy.P2P_POINT_TO_POINT)
                .build()
            client.startDiscovery(
                ProtocolConstants.NEARBY_SERVICE_ID,
                endpointDiscoveryCallback,
                discOptions,
            ).addOnFailureListener { err ->
                Log.w(TAG, "Nearby discovery unavailable: ${err.message}")
            }
            nearbyActive = true
        } catch (e: SecurityException) {
            Log.w(TAG, "Nearby Connections permission missing", e)
        } catch (e: Exception) {
            Log.w(TAG, "Nearby Connections failed to start", e)
        }
    }

    fun stopNearbyDiscovery() {
        if (!nearbyActive) return
        try {
            nearbyClient?.stopAdvertising()
            nearbyClient?.stopDiscovery()
        } catch (_: Exception) {
        }
        nearbyActive = false
        nearbyDiscoveredEndpoints.clear()
        peerIdToEndpoint.clear()
    }

    fun openP2pChannel(peerId: String, callback: (Result<String>) -> Unit) {
        val client = nearbyClient
        if (client == null || !hasNearbyConnections()) {
            callback(
                Result.failure(
                    FlutterError(
                        "P2P_UNAVAILABLE",
                        "Nearby Connections is unavailable on this device.",
                        null,
                    )
                )
            )
            return
        }

        val endpointId = peerIdToEndpoint[peerId]
            ?: peerId.removePrefix("nearby:").takeIf { nearbyDiscoveredEndpoints.containsKey(it) }

        if (endpointId == null) {
            callback(
                Result.failure(
                    FlutterError("PEER_NOT_FOUND", "No Nearby Connections endpoint found for $peerId", null)
                )
            )
            return
        }

        if (connectedEndpoints[endpointId] == true) {
            val channelId = startOutgoingStreamChannel(client, endpointId)
            callback(Result.success(channelId))
            return
        }

        pendingOpenCallbacks[endpointId] = callback
        val localName = activeDiscoveryConfig?.deviceName ?: Build.MODEL ?: "BurnDrop Android"
        client.requestConnection(localName, endpointId, connectionLifecycleCallback)
            .addOnFailureListener { err ->
                pendingOpenCallbacks.remove(endpointId)?.invoke(
                    Result.failure(FlutterError("P2P_CONNECT_FAILED", err.message, null))
                )
            }
    }

    fun writeP2pChannel(channelId: String, data: ByteArray, callback: (Result<Unit>) -> Unit) {
        val channel = activeChannels[channelId]
        if (channel == null || channel.closed.get()) {
            callback(Result.failure(FlutterError("CHANNEL_CLOSED", "P2P channel $channelId is closed", null)))
            return
        }
        try {
            // Dedicated single-thread writer executor preserves frame order and keeps the
            // PipedOutputStream writer thread alive for the lifetime of the channel so
            // PipedInputStream never throws IOException("Write end dead").
            channel.writerExecutor.execute {
                if (channel.closed.get()) {
                    mainHandler.post {
                        callback(Result.failure(FlutterError("CHANNEL_CLOSED", "P2P channel $channelId is closed", null)))
                    }
                    return@execute
                }
                try {
                    channel.outgoingOutput.write(data)
                    channel.outgoingOutput.flush()
                    mainHandler.post { callback(Result.success(Unit)) }
                } catch (e: Exception) {
                    closeChannelInternal(channelId, e.message ?: "Write error")
                    mainHandler.post {
                        callback(Result.failure(FlutterError("P2P_WRITE_FAILED", e.message, null)))
                    }
                }
            }
        } catch (e: RejectedExecutionException) {
            callback(Result.failure(FlutterError("CHANNEL_CLOSED", "P2P channel $channelId is closed", null)))
        }
    }

    fun closeP2pChannel(channelId: String) {
        closeChannelInternal(channelId, "closed_by_local")
    }

    private fun startOutgoingStreamChannel(client: ConnectionsClient, endpointId: String): String {
        val existingId = endpointToChannelId[endpointId]
        if (existingId != null && activeChannels.containsKey(existingId)) {
            return existingId
        }
        val channelId = "nearby-${UUID.randomUUID()}"
        val pipeOut = PipedOutputStream()
        val pipeIn = PipedInputStream(pipeOut, STREAM_PIPE_BUFFER_BYTES)
        val writerExecutor = Executors.newSingleThreadExecutor { runnable ->
            Thread(runnable, "burndrop-p2p-writer-$channelId").apply { isDaemon = true }
        }
        val channel = ActivePipeChannel(
            channelId = channelId,
            endpointId = endpointId,
            outgoingOutput = pipeOut,
            outgoingInput = pipeIn,
            writerExecutor = writerExecutor,
        )
        activeChannels[channelId] = channel
        endpointToChannelId[endpointId] = channelId
        client.sendPayload(endpointId, Payload.fromStream(pipeIn))
        return channelId
    }

    private fun closeChannelInternal(channelId: String, reason: String?) {
        val channel = activeChannels.remove(channelId) ?: return
        if (!channel.closed.compareAndSet(false, true)) return
        endpointToChannelId.remove(channel.endpointId, channelId)
        try {
            channel.outgoingOutput.close()
        } catch (_: Exception) {
        }
        try {
            channel.outgoingInput.close()
        } catch (_: Exception) {
        }
        try {
            channel.writerExecutor.shutdownNow()
        } catch (_: Exception) {
        }
        try {
            nearbyClient?.disconnectFromEndpoint(channel.endpointId)
        } catch (_: Exception) {
        }
        connectedEndpoints.remove(channel.endpointId)
        onP2pChannelClosed(channelId, reason)
    }

    private val endpointDiscoveryCallback = object : EndpointDiscoveryCallback() {
        override fun onEndpointFound(endpointId: String, info: DiscoveredEndpointInfo) {
            val parts = info.endpointName.split("|", limit = 3)
            val nonceHex = parts.getOrNull(0)?.takeIf { it.length == 8 } ?: ""
            val roleRaw = parts.getOrNull(1)?.toIntOrNull()
            val displayName = parts.getOrNull(2)?.takeIf { it.isNotBlank() } ?: info.endpointName
            val peerId = "nearby:$endpointId"

            nearbyDiscoveredEndpoints[endpointId] = peerId
            peerIdToEndpoint[peerId] = endpointId

            onPeerDiscovered(
                DiscoveredPeer(
                    peerId = peerId,
                    displayName = displayName,
                    os = TransportOs.ANDROID,
                    role = TransportRole.ofRaw(roleRaw ?: TransportRole.SEND.raw) ?: TransportRole.SEND,
                    capabilitiesMask = ProtocolConstants.CAP_NEARBY_WIFI_P2P or ProtocolConstants.CAP_HOTSPOT,
                    sessionId = null,
                    sessionNonceHex = nonceHex,
                    transportHint = TransportHint.NEARBY,
                    rssi = null,
                    distanceMeters = null,
                    lanHost = null,
                    lanPort = null,
                )
            )
        }

        override fun onEndpointLost(endpointId: String) {
            val peerId = nearbyDiscoveredEndpoints.remove(endpointId) ?: "nearby:$endpointId"
            peerIdToEndpoint.remove(peerId)
            onPeerLost(peerId)
        }
    }

    private val connectionLifecycleCallback = object : ConnectionLifecycleCallback() {
        override fun onConnectionInitiated(endpointId: String, info: ConnectionInfo) {
            nearbyClient?.acceptConnection(endpointId, payloadCallback)
        }

        override fun onConnectionResult(endpointId: String, resolution: ConnectionResolution) {
            val client = nearbyClient ?: return
            if (resolution.status.statusCode == ConnectionsStatusCodes.STATUS_OK) {
                connectedEndpoints[endpointId] = true
                val channelId = startOutgoingStreamChannel(client, endpointId)
                val pending = pendingOpenCallbacks.remove(endpointId)
                if (pending != null) {
                    pending(Result.success(channelId))
                } else {
                    val peerId = nearbyDiscoveredEndpoints[endpointId] ?: "nearby:$endpointId"
                    onP2pChannelOpened(channelId, peerId)
                }
            } else {
                connectedEndpoints.remove(endpointId)
                pendingOpenCallbacks.remove(endpointId)?.invoke(
                    Result.failure(
                        FlutterError(
                            "P2P_CONNECT_REJECTED",
                            "Nearby connection failed (${resolution.status.statusCode})",
                            null,
                        )
                    )
                )
            }
        }

        override fun onDisconnected(endpointId: String) {
            connectedEndpoints.remove(endpointId)
            val channelId = endpointToChannelId[endpointId]
            if (channelId != null) {
                closeChannelInternal(channelId, "peer_disconnected")
            }
        }
    }

    private val payloadCallback = object : PayloadCallback() {
        override fun onPayloadReceived(endpointId: String, payload: Payload) {
            if (payload.type == Payload.Type.STREAM) {
                val inputStream = payload.asStream()?.asInputStream() ?: return
                val channelId = endpointToChannelId[endpointId] ?: run {
                    val client = nearbyClient ?: return
                    val id = startOutgoingStreamChannel(client, endpointId)
                    val peerId = nearbyDiscoveredEndpoints[endpointId] ?: "nearby:$endpointId"
                    onP2pChannelOpened(id, peerId)
                    id
                }
                readExecutor.execute {
                    val buf = ByteArray(STREAM_READ_BUFFER_BYTES)
                    try {
                        while (true) {
                            val read = inputStream.read(buf)
                            if (read < 0) break
                            if (read > 0) {
                                onP2pChannelData(channelId, buf.copyOf(read))
                            }
                        }
                        closeChannelInternal(channelId, "eof")
                    } catch (e: Exception) {
                        closeChannelInternal(channelId, e.message ?: "stream_error")
                    } finally {
                        try {
                            inputStream.close()
                        } catch (_: Exception) {
                        }
                    }
                }
            } else if (payload.type == Payload.Type.BYTES) {
                val bytes = payload.asBytes() ?: return
                val channelId = endpointToChannelId[endpointId] ?: return
                onP2pChannelData(channelId, bytes)
            }
        }

        override fun onPayloadTransferUpdate(endpointId: String, update: PayloadTransferUpdate) = Unit
    }

    fun dispose() {
        stopNearbyDiscovery()
        stopLocalHotspot()
        leaveHotspot()
        activeChannels.keys.toList().forEach { closeChannelInternal(it, "disposed") }
        try {
            nearbyClient?.stopAllEndpoints()
        } catch (_: Exception) {
        }
        readExecutor.shutdownNow()
    }
}
