package com.akashrahman.vendorconnect

import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.Context
import android.os.Build

/**
 * Shared push-notification helpers (v2.2).
 *
 * Flow: Supabase Database Webhook (access_requests / delete_requests
 * insert) -> Edge Function "notify" -> FCM -> this app. The web app
 * registers the device token (AndroidBridge.getFcmToken) into the
 * Supabase `device_tokens` table after an Admin / Super Admin logs in.
 */
object PushSupport {
    const val CHANNEL_ID = "vendorconnect_alerts"
    const val CHANNEL_NAME = "VendorConnect Alerts"
    const val EXTRA_TARGET = "target"
    const val TARGET_ACCESS_REQUESTS = "access_requests"
    const val TARGET_DELETE_REQUESTS = "delete_requests"

    private const val PREFS = "vendorconnect_push"
    private const val KEY_TOKEN = "fcm_token"

    /** Set by MainActivity while it is alive, so a token refresh can be
     *  pushed straight into the loaded web page. */
    @Volatile
    var tokenListener: ((String) -> Unit)? = null

    fun ensureChannel(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager =
            context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (manager.getNotificationChannel(CHANNEL_ID) != null) return
        val channel = NotificationChannel(
            CHANNEL_ID,
            CHANNEL_NAME,
            NotificationManager.IMPORTANCE_HIGH
        ).apply {
            description = "New access requests and delete requests"
            enableVibration(true)
        }
        manager.createNotificationChannel(channel)
    }

    fun saveToken(context: Context, token: String) {
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .edit().putString(KEY_TOKEN, token).apply()
        tokenListener?.invoke(token)
    }

    fun savedToken(context: Context): String =
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .getString(KEY_TOKEN, "") ?: ""

    /** Web deep link for a notification target, or null for plain home. */
    fun deepLinkUrl(target: String?): String? = when (target) {
        TARGET_ACCESS_REQUESTS -> MainActivity.APP_URL + "/?open=requests"
        TARGET_DELETE_REQUESTS -> MainActivity.APP_URL + "/?open=delete-requests"
        else -> null
    }
}
