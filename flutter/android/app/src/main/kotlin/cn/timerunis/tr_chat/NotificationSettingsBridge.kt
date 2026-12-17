package cn.timerunis.tr_chat

import android.app.Activity
import android.app.ActivityManager
import android.app.Notification
import android.app.NotificationManager
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.provider.Settings
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/** Read the public Android settings only. Vendor lock-screen controls can be stricter. */
class NotificationSettingsBridge(private val activity: Activity, messenger: BinaryMessenger) {
    private val notifications = activity.getSystemService(NotificationManager::class.java)
    private val pkg = activity.packageName
    private val appUri = Uri.fromParts("package", pkg, null)

    init {
        MethodChannel(messenger, "tr_chat/notification_settings").setMethodCallHandler { call, result ->
            when (call.method) {
                "status" -> result.success(status(call.arguments as String))
                "open" -> result.success(open(call.argument<String>("page"), call.argument<String>("id")))
                else -> result.notImplemented()
            }
        }
    }

    private fun status(id: String): Map<String, Boolean?> {
        val channels = Build.VERSION.SDK_INT >= Build.VERSION_CODES.O
        val channel = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            notifications.getNotificationChannel(id)
        } else null
        val filter = notifications.currentInterruptionFilter
        return mapOf(
            "allowed" to notifications.areNotificationsEnabled(),
            "channels" to channels,
            "exists" to (channel != null),
            "blocked" to (channel?.importance == NotificationManager.IMPORTANCE_NONE),
            "hidden" to (channel?.lockscreenVisibility == Notification.VISIBILITY_SECRET),
            "restricted" to (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P &&
                activity.getSystemService(ActivityManager::class.java).isBackgroundRestricted),
            "exempt" to activity.getSystemService(PowerManager::class.java)
                .isIgnoringBatteryOptimizations(pkg),
            "dnd" to when (filter) {
                NotificationManager.INTERRUPTION_FILTER_ALL -> false
                NotificationManager.INTERRUPTION_FILTER_UNKNOWN -> null
                else -> true
            },
        )
    }

    private fun launch(intent: Intent): Boolean = runCatching {
        activity.startActivity(intent)
    }.isSuccess

    private fun open(page: String?, id: String?): Boolean {
        when (page) {
            "app", "channel" -> if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                if (page == "channel" && id != null && notifications.getNotificationChannel(id) != null) {
                    val channel = Intent(Settings.ACTION_CHANNEL_NOTIFICATION_SETTINGS)
                        .putExtra(Settings.EXTRA_APP_PACKAGE, pkg)
                        .putExtra(Settings.EXTRA_CHANNEL_ID, id)
                    if (launch(channel)) return true
                }
                val app = Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                    .putExtra(Settings.EXTRA_APP_PACKAGE, pkg)
                if (launch(app)) return true
            }
            "battery" -> {
                if (launch(Intent("android.settings.VIEW_ADVANCED_POWER_USAGE_DETAIL", appUri))) return true
            }
            "dnd" -> return launch(Intent("android.settings.ZEN_MODE_SETTINGS")) ||
                launch(Intent(Settings.ACTION_SOUND_SETTINGS))
            else -> return false
        }
        return launch(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, appUri))
    }
}
