package app.veil.mobile.notifications

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.Build
import androidx.core.app.NotificationCompat
import com.google.firebase.messaging.FirebaseMessagingService
import com.google.firebase.messaging.RemoteMessage
import app.veil.mobile.MainActivity
import app.veil.mobile.R
import app.veil.mobile.VeilApplication
import app.veil.mobile.core.VeilLog

/**
 * Receives Firebase Cloud Messaging pushes. This is the path that works when
 * the app is force-stopped; the foreground service is only a fallback while the
 * process is alive.
 */
class VeilMessagingService : FirebaseMessagingService() {
    override fun onNewToken(token: String) {
        VeilLog.d("fcm.token", "len" to token.length)
        (application as? VeilApplication)?.model?.registerPushToken(token)
    }

    override fun onMessageReceived(message: RemoteMessage) {
        val app = application as? VeilApplication
        VeilLog.d(
            "fcm.received",
            "from" to message.from,
            "notification" to (message.notification != null),
            "dataKeys" to message.data.keys.joinToString(","),
            "foreground" to (app?.isForeground == true),
        )
        if (app?.isForeground == true) {
            VeilLog.d("fcm.skip", "reason" to "foreground")
            return
        }
        // Notification payloads are drawn by Android itself, including when
        // the process was killed and cannot start this service. Posting again
        // here produced duplicate updates and the "one notification keeps
        // replacing itself" behavior.
        if (message.notification != null) {
            VeilLog.d("fcm.handled.by.system", "channel" to message.notification?.channelId)
            return
        }
        val settings = getSharedPreferences("veil-settings", Context.MODE_PRIVATE)
        if (!settings.getBoolean("notify.messages", true)) {
            VeilLog.d("fcm.skip", "reason" to "setting_off")
            return
        }
        val manager = getSystemService(NotificationManager::class.java) ?: return
        if (Build.VERSION.SDK_INT >= 33 &&
            checkSelfPermission(android.Manifest.permission.POST_NOTIFICATIONS) !=
            android.content.pm.PackageManager.PERMISSION_GRANTED
        ) {
            VeilLog.w("fcm.skip", "reason" to "permission")
            return
        }

        val sound = settings.getBoolean("notify.sound", false)
        val channelId = if (sound) "messages-v2" else "messages-v2-silent"
        if (Build.VERSION.SDK_INT >= 26) {
            manager.createNotificationChannel(
                NotificationChannel(channelId, "Messages", NotificationManager.IMPORTANCE_HIGH).apply {
                    enableVibration(sound)
                    setShowBadge(true)
                    if (!sound) setSound(null, null)
                },
            )
        }
        if (!manager.areNotificationsEnabled()) {
            VeilLog.w("fcm.skip", "reason" to "notifications_disabled")
            return
        }
        if (Build.VERSION.SDK_INT >= 30 && manager.areNotificationsPaused()) {
            VeilLog.w("fcm.skip", "reason" to "paused")
            return
        }
        val channel = manager.getNotificationChannel(channelId)
        if (channel != null && channel.importance == NotificationManager.IMPORTANCE_NONE) {
            VeilLog.w("fcm.skip", "reason" to "channel_blocked", "id" to channelId)
            return
        }
        val data = message.data
        val title = data["title"] ?: message.notification?.title ?: "Veil"
        val body = data["body"] ?: message.notification?.body ?: "New message"
        val conversationId = data["conversationId"].orEmpty()
        val messageId = data["messageId"].orEmpty()
        // The live socket also posts a local notification when the process is
        // alive. FCM may deliver the same message moments later; the marker
        // prevents a duplicate banner while still allowing the next message to
        // alert normally.
        if (messageId.isNotBlank() && settings.getBoolean("notified.$messageId", false)) {
            VeilLog.d("fcm.skip", "reason" to "duplicate", "id" to messageId)
            return
        }
        val launch = Intent(this, MainActivity::class.java)
            .putExtra("conversationId", conversationId)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
        val pending = PendingIntent.getActivity(
            this,
            conversationId.hashCode(),
            launch,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val id = if (messageId.isNotBlank()) {
            ("msg-" + messageId).hashCode()
        } else {
            ("msg-" + conversationId + "-" + System.currentTimeMillis()).hashCode()
        }
        val replyIntent = Intent(this, ReplyReceiver::class.java)
            .putExtra("conversationId", conversationId)
            .putExtra("messageId", messageId)
        val replyPending = PendingIntent.getBroadcast(
            this,
            ("reply-" + messageId.ifBlank { conversationId }).hashCode(),
            replyIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_MUTABLE,
        )
        val remoteInput = androidx.core.app.RemoteInput.Builder("text")
            .setLabel("Reply to $title")
            .build()
        val replyAction = NotificationCompat.Action.Builder(
            android.R.drawable.ic_menu_send,
            "Reply",
            replyPending,
        ).addRemoteInput(remoteInput).setAllowGeneratedReplies(true).build()
        val notification = NotificationCompat.Builder(this, channelId)
            .setSmallIcon(R.drawable.ic_stat_veil)
            .setContentTitle(title)
            .setContentText(body)
            .setStyle(NotificationCompat.BigTextStyle().bigText(body))
            .setContentIntent(pending)
            .addAction(replyAction)
            .setAutoCancel(true)
            .setWhen(System.currentTimeMillis())
            .setShowWhen(true)
            .setOnlyAlertOnce(true)
            .setPriority(NotificationCompat.PRIORITY_MAX)
            .setCategory(NotificationCompat.CATEGORY_MESSAGE)
            .setDefaults(if (sound) android.app.Notification.DEFAULT_ALL else 0)
            .setGroup("veil-messages")
            .setGroupAlertBehavior(NotificationCompat.GROUP_ALERT_CHILDREN)
            .build()
        manager.notify(id, notification)
        VeilLog.d(
            "fcm.posted", "id" to id, "conversation" to conversationId,
            "sound" to sound, "title" to title,
        )
        if (messageId.isNotBlank()) {
            settings.edit().putBoolean("notified.$messageId", true).apply()
        }
    }
}
