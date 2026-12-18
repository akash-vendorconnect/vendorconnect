package com.akashrahman.vendorconnect

import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import androidx.core.app.NotificationCompat
import com.google.firebase.messaging.FirebaseMessagingService
import com.google.firebase.messaging.RemoteMessage

/**
 * Receives FCM push alerts (v2.2):
 *  - new access request  -> Admins + Super Admin, tap opens Access Requests
 *  - new delete request  -> Super Admin only,    tap opens Delete Requests
 *
 * The Edge Function sends a data+notification payload; we always build
 * the notification ourselves so the tap intent carries the target tab,
 * including when the app is in the foreground.
 */
class VendorConnectMessagingService : FirebaseMessagingService() {

    override fun onNewToken(token: String) {
        super.onNewToken(token)
        // Stored for AndroidBridge.getFcmToken(); if the web page is
        // already loaded, MainActivity forwards it into the page so the
        // device_tokens row is refreshed without a restart.
        PushSupport.saveToken(this, token)
    }

    override fun onMessageReceived(message: RemoteMessage) {
        super.onMessageReceived(message)
        PushSupport.ensureChannel(this)

        val target = message.data[PushSupport.EXTRA_TARGET]
        val title = message.data["title"]
            ?: message.notification?.title
            ?: "VendorConnect"
        val body = message.data["body"]
            ?: message.notification?.body
            ?: "You have a new request to review."

        val intent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP
            if (target != null) putExtra(PushSupport.EXTRA_TARGET, target)
        }
        val pendingIntent = PendingIntent.getActivity(
            this,
            (target ?: "home").hashCode(),
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val notification = NotificationCompat.Builder(this, PushSupport.CHANNEL_ID)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle(title)
            .setContentText(body)
            .setStyle(NotificationCompat.BigTextStyle().bigText(body))
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setCategory(NotificationCompat.CATEGORY_MESSAGE)
            .setAutoCancel(true)
            .setContentIntent(pendingIntent)
            .build()

        val manager =
            getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        // One alert per target tab: a newer request replaces the older
        // unread alert instead of stacking duplicates.
        val id = when (target) {
            PushSupport.TARGET_ACCESS_REQUESTS -> 2201
            PushSupport.TARGET_DELETE_REQUESTS -> 2202
            else -> 2200
        }
        manager.notify(id, notification)
    }
}
