package app.veil.mobile.data

import android.content.Context
import android.media.MediaRecorder
import android.os.Build
import java.io.File
import java.util.UUID

/** Small AAC/M4A recorder used for native voice messages. */
class VoiceRecorder(private val context: Context) {
    private var recorder: MediaRecorder? = null
    private var output: File? = null

    fun start(): Boolean {
        val file = File(context.cacheDir, "voice-${UUID.randomUUID()}.m4a")
        val media = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) MediaRecorder(context) else @Suppress("DEPRECATION") MediaRecorder()
        return try {
            media.setAudioSource(MediaRecorder.AudioSource.MIC)
            media.setOutputFormat(MediaRecorder.OutputFormat.MPEG_4)
            media.setAudioEncoder(MediaRecorder.AudioEncoder.AAC)
            media.setAudioSamplingRate(44_100)
            media.setAudioEncodingBitRate(64_000)
            media.setOutputFile(file.absolutePath)
            media.prepare()
            media.start()
            recorder = media
            output = file
            true
        } catch (error: Throwable) {
            runCatching { media.release() }
            file.delete()
            false
        }
    }

    fun stop(): File? {
        val media = recorder ?: return null
        recorder = null
        return try {
            media.stop()
            media.release()
            output?.takeIf { it.length() > 0 }
        } catch (error: Throwable) {
            runCatching { media.release() }
            output?.delete()
            null
        } finally {
            output = null
        }
    }

    fun cancel() {
        runCatching { recorder?.stop() }
        runCatching { recorder?.release() }
        recorder = null
        output?.delete()
        output = null
    }
}
