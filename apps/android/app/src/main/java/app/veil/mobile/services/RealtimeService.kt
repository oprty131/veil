package app.veil.mobile.services

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.IBinder
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat
import app.veil.mobile.MainActivity
import app.veil.mobile.R

/**
 * Keeps the realtime connection alive after the app leaves the foreground.
 *
 * This install does not ship an FCM project, so a data-sync foreground service
 * is the transport that makes notifications arrive while the activity is
 * backgrounded or dismissed. It is only started when the user has enabled
 * message or call notifications, and it uses a silent, low-importance
 * notification so it does not intrude.
 */
class RealtimeService : Service() {
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        startForeground(NOTIFICATION_ID, notification())
        return START_STICKY
    }

    private fun notification(): Notification {
        val manager = getSystemService(NotificationManager::class.java)
        if (Build.VERSION.SDK_INT >= 26) {
            val channel = NotificationChannel(
                CHANNEL_ID,
                "Background connection",
                NotificationManager.IMPORTANCE_LOW,
            ).apply {
                description = "Delivers messages while Veil is in the background"
                setShowBadge(false)
                enableVibration(false)
                setSound(null, null)
            }
            manager?.createNotificationChannel(channel)
        }
        val open = Intent(this, MainActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        val pending = PendingIntent.getActivity(
            this,
            913,
            open,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_stat_veil)
            .setContentTitle("Veil is listening")
            .setContentText("Notifications stay on while you are away")
            .setContentIntent(pending)
            .setOngoing(true)
            .setShowWhen(false)
            .setSilent(true)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .build()
    }

    companion object {
        private const val CHANNEL_ID = "veil-realtime"
        private const val NOTIFICATION_ID = 42

        fun start(context: Context) {
            val intent = Intent(context, RealtimeService::class.java)
            runCatching { ContextCompat.startForegroundService(context, intent) }
        }

        fun stop(context: Context) {
            runCatching { context.stopService(Intent(context, RealtimeService::class.java)) }
        }
    }
}
