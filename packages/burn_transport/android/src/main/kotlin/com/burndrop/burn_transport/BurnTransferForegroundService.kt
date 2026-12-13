package com.burndrop.burn_transport

import android.Manifest
import android.app.Activity
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.util.Log
import androidx.core.app.ActivityCompat
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat

/**
 * Connected-device Foreground Service keeping active BurnDrop album transfers alive
 * on Android 12–16 (Google Pixel). Handles Android 14+ (API 34+) connectedDevice
 * runtime permission requirements gracefully without ever throwing an uncaught
 * SecurityException or crashing on emulators / denied-permission devices.
 */
class BurnTransferForegroundService : Service() {

    companion object {
        private const val TAG = "BurnTransferFGS"
        const val CHANNEL_ID = "burndrop_transfer_channel"
        const val NOTIFICATION_ID = 4109

        const val ACTION_START = "com.burndrop.burn_transport.action.START_TRANSFER"
        const val ACTION_UPDATE = "com.burndrop.burn_transport.action.UPDATE_TRANSFER"
        const val ACTION_STOP = "com.burndrop.burn_transport.action.STOP_TRANSFER"

        const val EXTRA_TITLE = "title"
        const val EXTRA_SUBTITLE = "subtitle"
        const val EXTRA_PROGRESS = "progress"

        @Volatile
        private var currentTitle: String = "BurnDrop Transfer"

        fun hasConnectedDevicePermission(context: Context): Boolean {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                return true
            }
            val btConnect = ContextCompat.checkSelfPermission(
                context,
                Manifest.permission.BLUETOOTH_CONNECT
            ) == PackageManager.PERMISSION_GRANTED
            val nearbyWifi = ContextCompat.checkSelfPermission(
                context,
                Manifest.permission.NEARBY_WIFI_DEVICES
            ) == PackageManager.PERMISSION_GRANTED
            return btConnect || nearbyWifi
        }

        /**
         * Safely starts the foreground service. Returns true if the service was started,
         * or false if Android 14+ connectedDevice permissions are not granted (in which case
         * the transfer continues safely in foreground Activity mode).
         */
        fun start(context: Context, title: String, subtitle: String, progress: Int): Boolean {
            if (!hasConnectedDevicePermission(context)) {
                Log.w(TAG, "Skipping connectedDevice FGS start: required runtime permission missing")
                return false
            }
            val intent = Intent(context, BurnTransferForegroundService::class.java).apply {
                action = ACTION_START
                putExtra(EXTRA_TITLE, title)
                putExtra(EXTRA_SUBTITLE, subtitle)
                putExtra(EXTRA_PROGRESS, progress.coerceIn(0, 100))
            }
            return try {
                ContextCompat.startForegroundService(context, intent)
                true
            } catch (e: SecurityException) {
                Log.w(TAG, "SecurityException starting transfer FGS; continuing in activity mode", e)
                false
            } catch (e: IllegalStateException) {
                Log.w(TAG, "IllegalStateException starting transfer FGS (background restricted)", e)
                false
            } catch (e: Exception) {
                Log.w(TAG, "Unexpected error starting transfer FGS", e)
                false
            }
        }

        fun update(context: Context, subtitle: String, progress: Int) {
            val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
                ?: return
            ensureChannel(nm)
            try {
                val notification = buildNotification(
                    context = context,
                    title = currentTitle,
                    subtitle = subtitle,
                    progress = progress.coerceIn(0, 100),
                )
                nm.notify(NOTIFICATION_ID, notification)
            } catch (e: SecurityException) {
                Log.w(TAG, "POST_NOTIFICATIONS denied while updating progress notification", e)
            }
        }

        fun stop(context: Context) {
            try {
                context.stopService(Intent(context, BurnTransferForegroundService::class.java))
            } catch (e: Exception) {
                Log.w(TAG, "Failed to stop transfer FGS cleanly", e)
            }
        }

        private fun ensureChannel(nm: NotificationManager) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                if (nm.getNotificationChannel(CHANNEL_ID) == null) {
                    val channel = NotificationChannel(
                        CHANNEL_ID,
                        "Album Burns & Transfers",
                        NotificationManager.IMPORTANCE_LOW
                    ).apply {
                        description = "Shows progress while burning or receiving an album over local Wi-Fi."
                        setShowBadge(false)
                    }
                    nm.createNotificationChannel(channel)
                }
            }
        }

        private fun buildNotification(
            context: Context,
            title: String,
            subtitle: String,
            progress: Int,
        ): Notification {
            val launchIntent = context.packageManager.getLaunchIntentForPackage(context.packageName)
            val pendingIntent = launchIntent?.let {
                PendingIntent.getActivity(
                    context,
                    0,
                    it,
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
                )
            }

            return NotificationCompat.Builder(context, CHANNEL_ID)
                .setSmallIcon(android.R.drawable.stat_sys_upload)
                .setContentTitle(title)
                .setContentText(subtitle)
                .setOngoing(true)
                .setOnlyAlertOnce(true)
                .setSilent(true)
                .setPriority(NotificationCompat.PRIORITY_LOW)
                .setCategory(NotificationCompat.CATEGORY_PROGRESS)
                .setProgress(100, progress.coerceIn(0, 100), progress <= 0)
                .apply {
                    if (pendingIntent != null) {
                        setContentIntent(pendingIntent)
                    }
                }
                .build()
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_STOP -> {
                stopForegroundCompat()
                stopSelf()
                return START_NOT_STICKY
            }
            ACTION_START, ACTION_UPDATE, null -> {
                val title = intent?.getStringExtra(EXTRA_TITLE)?.takeIf { it.isNotBlank() }
                    ?: currentTitle
                currentTitle = title
                val subtitle = intent?.getStringExtra(EXTRA_SUBTITLE) ?: "Transferring album…"
                val progress = intent?.getIntExtra(EXTRA_PROGRESS, 0) ?: 0

                val nm = getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
                if (nm != null) {
                    ensureChannel(nm)
                }
                val notification = buildNotification(this, title, subtitle, progress)

                try {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                        startForeground(
                            NOTIFICATION_ID,
                            notification,
                            ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE
                        )
                    } else {
                        startForeground(NOTIFICATION_ID, notification)
                    }
                } catch (e: SecurityException) {
                    Log.w(TAG, "Cannot enter connectedDevice foreground state: ${e.message}")
                    stopSelf()
                    return START_NOT_STICKY
                } catch (e: Exception) {
                    Log.w(TAG, "Foreground promotion failed: ${e.message}")
                    stopSelf()
                    return START_NOT_STICKY
                }
            }
        }
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        stopForegroundCompat()
        super.onDestroy()
    }

    private fun stopForegroundCompat() {
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                stopForeground(STOP_FOREGROUND_REMOVE)
            } else {
                @Suppress("DEPRECATION")
                stopForeground(true)
            }
        } catch (_: Exception) {
        }
    }
}

/**
 * Centralized Android 8–16 runtime permission inspector and requester.
 * Handles Pixel Android 12–16 granular permissions (BLUETOOTH_*, UWB_RANGING,
 * NEARBY_WIFI_DEVICES, POST_NOTIFICATIONS, ACCESS_FINE_LOCATION fallback) gracefully.
 */
internal class PermissionCoordinator(private val context: Context) {

    companion object {
        const val REQUEST_CODE_TRANSPORT = 4101
    }

    private var pendingCallback: ((Result<PermissionStatusResult>) -> Unit)? = null
    private var requestedPermissions: List<String> = emptyList()

    fun isBluetoothGranted(): Boolean {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            isGranted(Manifest.permission.BLUETOOTH_SCAN) &&
                isGranted(Manifest.permission.BLUETOOTH_ADVERTISE) &&
                isGranted(Manifest.permission.BLUETOOTH_CONNECT)
        } else {
            isGranted(Manifest.permission.ACCESS_FINE_LOCATION)
        }
    }

    fun isBluetoothScanGranted(): Boolean {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            isGranted(Manifest.permission.BLUETOOTH_SCAN)
        } else {
            isGranted(Manifest.permission.ACCESS_FINE_LOCATION)
        }
    }

    fun isBluetoothAdvertiseGranted(): Boolean {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            isGranted(Manifest.permission.BLUETOOTH_ADVERTISE)
        } else {
            true
        }
    }

    fun isBluetoothConnectGranted(): Boolean {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            isGranted(Manifest.permission.BLUETOOTH_CONNECT)
        } else {
            true
        }
    }

    fun isUwbGranted(): Boolean {
        val hasHardware = context.packageManager.hasSystemFeature("android.hardware.uwb")
        if (!hasHardware) return false
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            isGranted(Manifest.permission.UWB_RANGING)
        } else {
            false
        }
    }

    fun isNearbyWifiGranted(): Boolean {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            isGranted(Manifest.permission.NEARBY_WIFI_DEVICES)
        } else {
            isGranted(Manifest.permission.ACCESS_FINE_LOCATION)
        }
    }

    fun isLocationGranted(): Boolean {
        return isGranted(Manifest.permission.ACCESS_FINE_LOCATION) ||
            isGranted(Manifest.permission.ACCESS_COARSE_LOCATION)
    }

    fun isNotificationsGranted(): Boolean {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            isGranted(Manifest.permission.POST_NOTIFICATIONS)
        } else {
            true
        }
    }

    fun currentStatus(activity: Activity?, permanentlyDenied: Boolean = false): PermissionStatusResult {
        val bt = isBluetoothGranted()
        val uwb = isUwbGranted()
        val wifi = isNearbyWifiGranted()
        val loc = isLocationGranted()
        val notif = isNotificationsGranted()

        val missing = mutableListOf<String>()
        if (!bt) missing.add("Bluetooth (head-to-head discovery)")
        if (!wifi) missing.add("Nearby Wi-Fi Devices (high-speed off-grid transfers)")
        if (!notif && Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            missing.add("Notifications (active burn progress)")
        }

        val rationale = if (missing.isEmpty()) {
            null
        } else {
            "Enable ${missing.joinToString(", ")} in Android settings for seamless head-to-head album burning."
        }

        return PermissionStatusResult(
            bluetoothGranted = bt,
            uwbGranted = uwb,
            nearbyWifiGranted = wifi,
            locationGranted = loc,
            notificationsGranted = notif,
            permanentlyDenied = permanentlyDenied,
            rationale = rationale,
        )
    }

    fun requestAll(activity: Activity?, callback: (Result<PermissionStatusResult>) -> Unit) {
        val permsToRequest = buildRuntimePermissionList().filterNot { isGranted(it) }
        if (activity == null || permsToRequest.isEmpty()) {
            callback(Result.success(currentStatus(activity, permanentlyDenied = false)))
            return
        }

        // Complete any superseded request safely so Pigeon reply is never leaked.
        pendingCallback?.let { old ->
            old(Result.success(currentStatus(activity, permanentlyDenied = false)))
        }
        pendingCallback = callback
        requestedPermissions = permsToRequest

        try {
            ActivityCompat.requestPermissions(
                activity,
                permsToRequest.toTypedArray(),
                REQUEST_CODE_TRANSPORT,
            )
        } catch (e: Exception) {
            pendingCallback = null
            requestedPermissions = emptyList()
            callback(Result.success(currentStatus(activity, permanentlyDenied = false)))
        }
    }

    fun onRequestPermissionsResult(
        activity: Activity?,
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ): Boolean {
        if (requestCode != REQUEST_CODE_TRANSPORT) return false
        val cb = pendingCallback ?: return false
        pendingCallback = null

        var anyPermanentlyDenied = false
        if (activity != null) {
            for (i in permissions.indices) {
                val perm = permissions[i]
                val granted = i < grantResults.size && grantResults[i] == PackageManager.PERMISSION_GRANTED
                if (!granted && !ActivityCompat.shouldShowRequestPermissionRationale(activity, perm)) {
                    // Only count core transport permissions as permanently denied.
                    if (perm == Manifest.permission.BLUETOOTH_SCAN ||
                        perm == Manifest.permission.BLUETOOTH_CONNECT ||
                        perm == Manifest.permission.BLUETOOTH_ADVERTISE ||
                        perm == Manifest.permission.NEARBY_WIFI_DEVICES
                    ) {
                        anyPermanentlyDenied = true
                    }
                }
            }
        }
        requestedPermissions = emptyList()
        cb(Result.success(currentStatus(activity, permanentlyDenied = anyPermanentlyDenied)))
        return true
    }

    private fun buildRuntimePermissionList(): List<String> {
        val list = mutableListOf<String>()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            list.add(Manifest.permission.BLUETOOTH_SCAN)
            list.add(Manifest.permission.BLUETOOTH_ADVERTISE)
            list.add(Manifest.permission.BLUETOOTH_CONNECT)
            if (context.packageManager.hasSystemFeature("android.hardware.uwb")) {
                list.add(Manifest.permission.UWB_RANGING)
            }
        } else {
            list.add(Manifest.permission.ACCESS_FINE_LOCATION)
        }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            list.add(Manifest.permission.NEARBY_WIFI_DEVICES)
            list.add(Manifest.permission.POST_NOTIFICATIONS)
        } else if (!list.contains(Manifest.permission.ACCESS_FINE_LOCATION)) {
            list.add(Manifest.permission.ACCESS_FINE_LOCATION)
        }
        return list
    }

    private fun isGranted(permission: String): Boolean {
        return ContextCompat.checkSelfPermission(context, permission) ==
            PackageManager.PERMISSION_GRANTED
    }
}
