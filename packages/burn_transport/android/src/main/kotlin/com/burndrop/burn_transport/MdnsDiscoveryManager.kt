package com.burndrop.burn_transport

import android.content.Context
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.net.wifi.WifiManager
import android.os.Build
import android.util.Log
import java.net.Inet4Address
import java.net.InetAddress
import java.net.NetworkInterface
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors

/**
 * Android mDNS (`_cdburn._tcp`) registration & discovery via [NsdManager].
 *
 * Advertises TXT records per TRANSFER_PROTOCOL.md §4:
 * `ver=1`, `nonce=<8-hex>`, `sid=<32-hex>` (optional), `role=send|recv`,
 * `os=android`, `name=<device_label>`, `caps=<decimal>`.
 *
 * Acquires [WifiManager.MulticastLock] ONLY while discovery is active and always
 * releases it in [stop] to preserve Pixel battery life.
 */
internal class MdnsDiscoveryManager(
    private val context: Context,
    private val onPeerDiscovered: (DiscoveredPeer) -> Unit,
    private val onPeerLost: (String) -> Unit,
    private val onError: (String, String) -> Unit,
) {
    companion object {
        private const val TAG = "BurnMdns"
        private const val SERVICE_TYPE = "_cdburn._tcp."
    }

    private val nsdManager: NsdManager? =
        context.getSystemService(Context.NSD_SERVICE) as? NsdManager
    private val wifiManager: WifiManager? =
        context.applicationContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager
    private val resolveExecutor = Executors.newSingleThreadExecutor()

    private var multicastLock: WifiManager.MulticastLock? = null
    private var registrationListener: NsdManager.RegistrationListener? = null
    private var discoveryListener: NsdManager.DiscoveryListener? = null
    private var registeredServiceName: String? = null
    private var localNonceHex: String = ""
    private val discoveredServices = ConcurrentHashMap<String, String>() // serviceName -> peerId
    private val activeInfoCallbacks = ConcurrentHashMap<String, NsdManager.ServiceInfoCallback>()

    fun start(config: DiscoveryConfig) {
        stop()
        localNonceHex = config.sessionNonceHex.lowercase()
        val nsd = nsdManager ?: run {
            Log.w(TAG, "NsdManager unavailable on this device")
            return
        }

        acquireMulticastLock()
        startBrowse(nsd)
        // Register mDNS service whenever we have a TCP port (or dummy port 9 for receiver presence).
        val advertisePort = if (config.tcpPort > 0L) config.tcpPort.toInt() else 9
        registerService(nsd, config, advertisePort)
    }

    fun stop() {
        val nsd = nsdManager

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE && nsd != null) {
            activeInfoCallbacks.values.forEach { cb ->
                try {
                    nsd.unregisterServiceInfoCallback(cb)
                } catch (_: Exception) {
                }
            }
        }
        activeInfoCallbacks.clear()

        discoveryListener?.let { listener ->
            try {
                nsd?.stopServiceDiscovery(listener)
            } catch (e: Exception) {
                Log.w(TAG, "Error stopping mDNS browse", e)
            }
        }
        discoveryListener = null

        registrationListener?.let { listener ->
            try {
                nsd?.unregisterService(listener)
            } catch (e: Exception) {
                Log.w(TAG, "Error unregistering mDNS service", e)
            }
        }
        registrationListener = null
        registeredServiceName = null
        discoveredServices.clear()
        releaseMulticastLock()
    }

    private fun registerService(nsd: NsdManager, config: DiscoveryConfig, port: Int) {
        val shortNonce = config.sessionNonceHex.lowercase().take(8).ifEmpty { "00000000" }
        val serviceInfo = NsdServiceInfo().apply {
            serviceName = "BurnDrop-$shortNonce"
            serviceType = SERVICE_TYPE
            setPort(port)
            setAttribute("ver", "1")
            setAttribute("nonce", shortNonce)
            setAttribute("role", if (config.role == TransportRole.SEND) "send" else "recv")
            setAttribute("os", "android")
            setAttribute("caps", config.capabilitiesMask.toString())
            setAttribute(
                "name",
                String(
                    ProtocolConstants.truncateUtf8(config.deviceName, ProtocolConstants.MAX_DEVICE_LABEL_BYTES),
                    Charsets.UTF_8,
                ),
            )
            config.sessionId?.takeIf { it.isNotBlank() }?.let { sid ->
                setAttribute("sid", sid.lowercase())
            }
        }

        val listener = object : NsdManager.RegistrationListener {
            override fun onServiceRegistered(info: NsdServiceInfo) {
                registeredServiceName = info.serviceName
                Log.d(TAG, "mDNS registered as ${info.serviceName} on port ${info.port}")
            }

            override fun onRegistrationFailed(info: NsdServiceInfo, errorCode: Int) {
                Log.w(TAG, "mDNS registration failed (code=$errorCode)")
                onError("MDNS_REGISTER_FAILED", "mDNS registration failed (code $errorCode)")
            }

            override fun onServiceUnregistered(info: NsdServiceInfo) {
                Log.d(TAG, "mDNS service unregistered: ${info.serviceName}")
            }

            override fun onUnregistrationFailed(info: NsdServiceInfo, errorCode: Int) {
                Log.w(TAG, "mDNS unregister failed (code=$errorCode)")
            }
        }
        registrationListener = listener
        try {
            nsd.registerService(serviceInfo, NsdManager.PROTOCOL_DNS_SD, listener)
        } catch (e: Exception) {
            Log.w(TAG, "registerService exception", e)
            onError("MDNS_REGISTER_FAILED", e.message ?: "Unable to register mDNS service")
        }
    }

    private fun startBrowse(nsd: NsdManager) {
        val listener = object : NsdManager.DiscoveryListener {
            override fun onStartDiscoveryFailed(serviceType: String, errorCode: Int) {
                Log.w(TAG, "mDNS browse start failed ($errorCode)")
                onError("MDNS_BROWSE_FAILED", "mDNS discovery failed to start (code $errorCode)")
            }

            override fun onStopDiscoveryFailed(serviceType: String, errorCode: Int) {
                Log.w(TAG, "mDNS browse stop failed ($errorCode)")
            }

            override fun onDiscoveryStarted(serviceType: String) {
                Log.d(TAG, "mDNS discovery started for $serviceType")
            }

            override fun onDiscoveryStopped(serviceType: String) {
                Log.d(TAG, "mDNS discovery stopped for $serviceType")
            }

            override fun onServiceFound(serviceInfo: NsdServiceInfo) {
                val name = serviceInfo.serviceName ?: return
                if (name == registeredServiceName) return
                resolveService(nsd, serviceInfo)
            }

            override fun onServiceLost(serviceInfo: NsdServiceInfo) {
                val name = serviceInfo.serviceName ?: return
                val peerId = discoveredServices.remove(name) ?: "mdns:$name"
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                    activeInfoCallbacks.remove(name)?.let { cb ->
                        try {
                            nsd.unregisterServiceInfoCallback(cb)
                        } catch (_: Exception) {
                        }
                    }
                }
                onPeerLost(peerId)
            }
        }

        discoveryListener = listener
        try {
            nsd.discoverServices(SERVICE_TYPE, NsdManager.PROTOCOL_DNS_SD, listener)
        } catch (e: Exception) {
            Log.w(TAG, "discoverServices exception", e)
            onError("MDNS_BROWSE_FAILED", e.message ?: "Unable to browse mDNS services")
        }
    }

    private fun resolveService(nsd: NsdManager, serviceInfo: NsdServiceInfo) {
        val serviceName = serviceInfo.serviceName ?: return
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            if (activeInfoCallbacks.containsKey(serviceName)) return
            val callback = object : NsdManager.ServiceInfoCallback {
                override fun onServiceInfoCallbackRegistrationFailed(errorCode: Int) {
                    activeInfoCallbacks.remove(serviceName)
                }

                override fun onServiceUpdated(resolved: NsdServiceInfo) {
                    emitResolvedPeer(resolved)
                }

                override fun onServiceLost() {
                    val peerId = discoveredServices.remove(serviceName) ?: "mdns:$serviceName"
                    activeInfoCallbacks.remove(serviceName)
                    onPeerLost(peerId)
                }

                override fun onServiceInfoCallbackUnregistered() {
                    activeInfoCallbacks.remove(serviceName)
                }
            }
            activeInfoCallbacks[serviceName] = callback
            try {
                nsd.registerServiceInfoCallback(serviceInfo, resolveExecutor, callback)
            } catch (e: Exception) {
                activeInfoCallbacks.remove(serviceName)
                Log.w(TAG, "registerServiceInfoCallback failed", e)
            }
        } else {
            @Suppress("DEPRECATION")
            try {
                nsd.resolveService(
                    serviceInfo,
                    object : NsdManager.ResolveListener {
                        override fun onResolveFailed(info: NsdServiceInfo, errorCode: Int) {
                            Log.w(TAG, "mDNS resolve failed for ${info.serviceName} (code=$errorCode)")
                        }

                        override fun onServiceResolved(resolved: NsdServiceInfo) {
                            emitResolvedPeer(resolved)
                        }
                    },
                )
            } catch (e: Exception) {
                Log.w(TAG, "resolveService exception", e)
            }
        }
    }

    private fun emitResolvedPeer(resolved: NsdServiceInfo) {
        val attrs = resolved.attributes ?: emptyMap()
        val nonce = attrs["nonce"]?.toString(Charsets.UTF_8)?.lowercase() ?: ""
        if (nonce.isNotEmpty() && nonce == localNonceHex) {
            return
        }

        val hostAddress = selectBestHostAddress(resolved) ?: return
        val port = resolved.port
        val roleStr = attrs["role"]?.toString(Charsets.UTF_8) ?: "send"
        val osStr = attrs["os"]?.toString(Charsets.UTF_8) ?: "unknown"
        val displayName = attrs["name"]?.toString(Charsets.UTF_8)?.takeIf { it.isNotBlank() }
            ?: resolved.serviceName
            ?: "Nearby BurnDrop"
        val sid = attrs["sid"]?.toString(Charsets.UTF_8)?.takeIf { it.isNotBlank() }
        val caps = attrs["caps"]?.toString(Charsets.UTF_8)?.toLongOrNull() ?: 0L

        val peerId = if (nonce.isNotEmpty()) "mdns:$nonce" else "mdns:${resolved.serviceName}"
        resolved.serviceName?.let { discoveredServices[it] = peerId }

        onPeerDiscovered(
            DiscoveredPeer(
                peerId = peerId,
                displayName = displayName,
                os = when (osStr.lowercase()) {
                    "ios" -> TransportOs.IOS
                    "android" -> TransportOs.ANDROID
                    else -> TransportOs.UNKNOWN
                },
                role = if (roleStr.lowercase() == "recv" || roleStr.lowercase() == "receive") {
                    TransportRole.RECEIVE
                } else {
                    TransportRole.SEND
                },
                capabilitiesMask = caps,
                sessionId = sid,
                sessionNonceHex = nonce,
                transportHint = TransportHint.MDNS,
                rssi = null,
                distanceMeters = null,
                lanHost = hostAddress,
                lanPort = if (port > 0 && port != 9) port.toLong() else null,
            )
        )
    }

    private fun selectBestHostAddress(info: NsdServiceInfo): String? {
        val addresses: List<InetAddress> = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            info.hostAddresses
        } else {
            @Suppress("DEPRECATION")
            listOfNotNull(info.host)
        }
        val ipv4 = addresses.firstOrNull { it is Inet4Address && !it.isLoopbackAddress }
        val chosen = ipv4 ?: addresses.firstOrNull { !it.isLoopbackAddress }
        return chosen?.hostAddress?.substringBefore('%')
    }

    private fun acquireMulticastLock() {
        try {
            if (multicastLock?.isHeld == true) return
            val lock = wifiManager?.createMulticastLock("BurnDropMdnsLock") ?: return
            lock.setReferenceCounted(false)
            lock.acquire()
            multicastLock = lock
        } catch (e: Exception) {
            Log.w(TAG, "Unable to acquire Wi-Fi MulticastLock", e)
        }
    }

    private fun releaseMulticastLock() {
        try {
            if (multicastLock?.isHeld == true) {
                multicastLock?.release()
            }
        } catch (_: Exception) {
        }
        multicastLock = null
    }

    fun getLocalIpv4Address(): String? {
        try {
            val interfaces = NetworkInterface.getNetworkInterfaces() ?: return null
            val candidates = mutableListOf<Pair<String, String>>()
            while (interfaces.hasMoreElements()) {
                val iface = interfaces.nextElement()
                if (!iface.isUp || iface.isLoopback || iface.isVirtual) continue
                val addrs = iface.inetAddresses
                while (addrs.hasMoreElements()) {
                    val addr = addrs.nextElement()
                    if (addr is Inet4Address && !addr.isLoopbackAddress && !addr.isLinkLocalAddress) {
                        val ip = addr.hostAddress ?: continue
                        candidates.add(iface.name.lowercase() to ip)
                    }
                }
            }
            // Prefer hotspot/Wi-Fi Direct/WLAN interfaces over cellular (rmnet/ccmni).
            val preferred = candidates.firstOrNull { (name, _) ->
                name.startsWith("swlan") ||
                    name.startsWith("ap") ||
                    name.startsWith("p2p") ||
                    name.startsWith("wlan") ||
                    name.startsWith("wifi")
            }
            return (preferred ?: candidates.firstOrNull { (name, _) ->
                !name.startsWith("rmnet") && !name.startsWith("ccmni") && !name.startsWith("tun")
            } ?: candidates.firstOrNull())?.second
        } catch (e: Exception) {
            Log.w(TAG, "Failed enumerating local IPv4 addresses", e)
            return null
        }
    }
}
