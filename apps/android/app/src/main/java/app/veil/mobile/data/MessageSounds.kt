package app.veil.mobile.data

import android.content.Context
import android.os.Build
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import android.media.AudioAttributes
import android.media.AudioManager
import android.media.SoundPool
import app.veil.mobile.R

/**
 * The small send "pop" from TikTok/Discord. It is played only when the phone
 * is in normal ringer mode; silent and vibrate stay silent.
 */
object MessageSounds {
    private var pool: SoundPool? = null
    private var popId = 0

    fun preload(context: Context) {
        if (pool != null) return
        val created = SoundPool.Builder()
            .setMaxStreams(2)
            .setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_MEDIA)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                    .build(),
            )
            .build()
        popId = created.load(context.applicationContext, R.raw.message_pop, 1)
        pool = created
    }

    fun sent(context: Context) {
        // A short vibration is deliberate: the send feedback should still be
        // felt when the phone is on silent, like the default phone keypad.
        runCatching { buzz(context) }
        val manager = context.getSystemService(AudioManager::class.java)
        if (manager?.ringerMode != AudioManager.RINGER_MODE_NORMAL) return
        preload(context)
        val sound = pool ?: return
        if (popId == 0) return
        sound.play(popId, 0.55f, 0.55f, 1, 0, 1f)
    }

    private fun buzz(context: Context) {
        val vibrator = if (Build.VERSION.SDK_INT >= 31) {
            context.getSystemService(VibratorManager::class.java)?.defaultVibrator
        } else {
            @Suppress("DEPRECATION")
            context.getSystemService(Vibrator::class.java)
        } ?: return
        if (!vibrator.hasVibrator()) return
        if (Build.VERSION.SDK_INT >= 26) {
            vibrator.vibrate(VibrationEffect.createOneShot(18, 92))
        } else {
            @Suppress("DEPRECATION")
            vibrator.vibrate(18)
        }
    }
}
