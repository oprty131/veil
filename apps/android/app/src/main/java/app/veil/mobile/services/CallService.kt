package app.veil.mobile.services

import android.Manifest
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
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat
import app.veil.mobile.MainActivity
import app.veil.mobile.R
import app.veil.mobile.core.VeilLog

/**
 * Keeps an active WebRTC call in the foreground.
 *
 * Since Android 11 the system stops microphone access for an app that leaves
 * the foreground, and Android 14 requires the microphone/camera foreground
 * service types for a call that continues while the screen is off. Without
 * this service a call went silent (and on some devices crashed) as soon as the
 * user locked the phone.
 */
class CallService : Service() {
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onTaskRemoved(rootIntent: Intent?) {
        // Swiping the task away is an explicit app close. Drop the media and
        // socket; the backend keeps the room dormant for a short rejoin window.
        (application as? app.veil.mobile.VeilApplication)?.model?.disconnectForAppClose()
        super.onTaskRemoved(rootIntent)
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        VeilLog.d("call.service.start", "action" to intent?.action, "screen" to intent?.getBooleanExtra(EXTRA_SCREEN, false))
        if (intent?.action == ACTION_STOP) {
            foregroundReady = false
            (application as? app.veil.mobile.VeilApplication)?.model?.endCall()
            stopForeground(STOP_FOREGROUND_REMOVE)
            stopSelf()
            return START_NOT_STICKY
        }
        val title = intent?.getStringExtra(EXTRA_TITLE)?.takeIf { it.isNotBlank() } ?: "Veil call"
        val video = intent?.getBooleanExtra(EXTRA_VIDEO, false) == true
        val screen = intent?.getBooleanExtra(EXTRA_SCREEN, false) == true
        val notification = notification(title)
        if (Build.VERSION.SDK_INT >= 30) {
            var types = ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE
            // MediaProjection needs its own FGS type before the projection is
            // handed out. Keep camera and projection independently: dropping
            // the camera type while sharing used to revoke the camera on
            // Android 14, and dropping projection caused silent share failures.
            if (screen) {
                types = types or ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION
            }
            if (video && ContextCompat.checkSelfPermission(this, Manifest.permission.CAMERA) ==
                PackageManager.PERMISSION_GRANTED
            ) {
                types = types or ServiceInfo.FOREGROUND_SERVICE_TYPE_CAMERA
            }
            VeilLog.d("call.service.types", "types" to types, "video" to video, "screen" to screen)
            try {
                startForeground(NOTIFICATION_ID, notification, types)
            } catch (error: RuntimeException) {
                android.util.Log.w("CallService", "typed foreground start failed; retrying minimal types", error)
                val fallback = if (screen) {
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE or ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION
                } else {
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE
                }
                try {
                    startForeground(NOTIFICATION_ID, notification, fallback)
                } catch (error: RuntimeException) {
                    android.util.Log.e("CallService", "foreground start failed", error)
                    stopSelf()
                    return START_NOT_STICKY
                }
            }
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
        foregroundReady = true
        VeilLog.d("call.service.foreground")
        return START_STICKY
    }

    private fun notification(title: String): Notification {
        val manager = getSystemService(NotificationManager::class.java)
        if (Build.VERSION.SDK_INT >= 26) {
            val channel = NotificationChannel(
                CHANNEL_ID,
                "Ongoing calls",
                NotificationManager.IMPORTANCE_LOW,
            ).apply {
                description = "Keeps a Veil call running while the screen is off"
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
            911,
            open,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val hangUp = PendingIntent.getService(
            this,
            912,
            Intent(this, CallService::class.java).setAction(ACTION_STOP),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_stat_veil)
            .setContentTitle(title)
            .setContentText("Tap to return to the call")
            .setContentIntent(pending)
            .setOngoing(true)
            .setShowWhen(false)
            .setCategory(NotificationCompat.CATEGORY_CALL)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .addAction(0, "End call", hangUp)
            .build()
    }

    companion object {
        private const val CHANNEL_ID = "veil-call"
        private const val NOTIFICATION_ID = 41
        private const val EXTRA_TITLE = "title"
        private const val EXTRA_VIDEO = "video"
        private const val EXTRA_SCREEN = "screen"
        private const val ACTION_STOP = "app.veil.mobile.call.STOP"

        @Volatile private var foregroundReady = false

        fun isForegroundReady(): Boolean = foregroundReady

        fun start(context: Context, title: String, video: Boolean, screen: Boolean = false) {
            foregroundReady = false
            val intent = Intent(context, CallService::class.java)
                .putExtra(EXTRA_TITLE, title)
                .putExtra(EXTRA_VIDEO, video)
                .putExtra(EXTRA_SCREEN, screen)
            runCatching { ContextCompat.startForegroundService(context, intent) }
        }

        fun stop(context: Context) {
            runCatching {
                context.getSystemService(NotificationManager::class.java)?.cancel(NOTIFICATION_ID)
            }
            runCatching { context.stopService(Intent(context, CallService::class.java)) }
        }
    }
}
