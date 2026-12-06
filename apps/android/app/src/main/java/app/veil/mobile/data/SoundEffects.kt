package app.veil.mobile.data

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioManager
import android.media.SoundPool
import app.veil.mobile.R

/**
 * Deliberately tiny feedback layer.
 *
 * Ordinary messages are completely silent. The only sounds are:
 *  - a soft two-note cue when someone genuinely joins a live call
 *  - a very short tick when a reply drag crosses its activation threshold
 */
object SoundEffects {
    private var callPool: SoundPool? = null
    private var uiPool: SoundPool? = null
    private var joinId = 0
    private var replyId = 0

    fun preload(context: Context) {
        if (callPool == null) {
            callPool = SoundPool.Builder()
                .setMaxStreams(2)
                .setAudioAttributes(
                    AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_VOICE_COMMUNICATION)
                        .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                        .build(),
                )
                .build()
            joinId = callPool!!.load(context.applicationContext, R.raw.call_join, 1)
        }
        if (uiPool == null) {
            uiPool = SoundPool.Builder()
                .setMaxStreams(1)
                .setAudioAttributes(
                    AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_ASSISTANCE_SONIFICATION)
                        .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                        .build(),
                )
                .build()
            replyId = uiPool!!.load(context.applicationContext, R.raw.reply_tick, 1)
        }
    }

    fun callJoined(context: Context) {
        preload(context)
        val sound = callPool ?: return
        if (joinId == 0) return
        sound.play(joinId, 0.55f, 0.55f, 1, 0, 1f)
    }

    fun replyActivated(context: Context) {
        val manager = context.getSystemService(AudioManager::class.java)
        if (manager?.ringerMode != AudioManager.RINGER_MODE_NORMAL) return
        preload(context)
        val sound = uiPool ?: return
        if (replyId == 0) return
        sound.play(replyId, 0.35f, 0.35f, 1, 0, 1f)
    }
}
