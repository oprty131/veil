package app.veil.mobile

import android.content.Context
import android.util.Base64
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import app.veil.mobile.core.VeilCore
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import java.util.UUID
import java.util.concurrent.ConcurrentLinkedQueue

/**
 * Runs the real Android/JNI Rust core on an emulator against production.
 *
 * It mirrors exactly what the composer does for image, multi-image and voice
 * sends, so "the message exists only on the phone" can be proven or disproven
 * without a physical device. The async event path is exercised too: the old
 * per-file sends depended on `upload.finished` / `attachment.uploaded` events.
 */
@RunWith(AndroidJUnit4::class)
class MediaDeliveryInstrumentedTest {
    private val base = "https://api.peeky.cc"
    private val cores = mutableListOf<VeilCore>()

    private val png = Base64.decode(
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==",
        Base64.DEFAULT,
    )

    private fun context(): Context = InstrumentationRegistry.getInstrumentation().targetContext

    private fun core(tag: String, events: ConcurrentLinkedQueue<String>? = null): Pair<VeilCore, JSONObject> {
        val dir = File(context().filesDir, "instrumented-$tag-${UUID.randomUUID()}").apply { mkdirs() }
        val core = VeilCore.create(dir.absolutePath) { event -> events?.add(event) }
        cores += core
        val username = "it$tag${System.currentTimeMillis() % 1_000_000}${(100..999).random()}"
        val data = JSONObject(
            core.raw(
                "auth.register",
                mapOf(
                    "baseUrl" to base,
                    "username" to username,
                    "password" to "password123",
                    "displayName" to "Instrumented $tag",
                    "device" to mapOf(
                        "id" to UUID.randomUUID().toString(),
                        "name" to "emulator",
                        "platform" to "android",
                    ),
                ),
            ),
        )
        return core to data.getJSONObject("session").getJSONObject("user")
    }

    private fun file(name: String, bytes: ByteArray): File =
        File(context().cacheDir, "$name-${UUID.randomUUID()}").apply { writeBytes(bytes) }

    private fun attachments(vararg files: Pair<File, String>): List<Map<String, String>> =
        files.map { (file, mime) ->
            mapOf(
                "path" to file.absolutePath,
                "filename" to file.name,
                "mime" to mime,
                "kind" to if (mime.startsWith("audio/")) "audio" else "image",
            )
        }

    private fun sendMany(core: VeilCore, conversation: String, items: List<Map<String, String>>): JSONObject =
        JSONObject(
            core.raw(
                "message.uploadMany",
                mapOf(
                    "conversationId" to conversation,
                    "clientId" to UUID.randomUUID().toString(),
                    "caption" to "",
                    "replyTo" to null,
                    "attachments" to items,
                ),
            ),
        )

    @Test(timeout = 300_000)
    fun imageVoiceAndMultiAttachmentAreStoredServerSide() {
        val events = ConcurrentLinkedQueue<String>()
        val (b, userB) = core("b", events)
        val (a, _) = core("a")
        val conversation = JSONObject(a.raw("chat.createDirect", mapOf("userId" to userB.getString("id"))))
        val conversationId = conversation.getString("id")

        val photo = file("photo.png", png)
        val imageMessage = sendMany(a, conversationId, attachments(photo to "image/png"))
        val imageId = imageMessage.getString("id")
        assertFalse("message id must come from the server", imageId.startsWith("local-"))
        assertEquals("image", imageMessage.getString("type"))
        assertEquals(1, imageMessage.getJSONArray("attachments").length())
        val imageAttachment = imageMessage.getJSONArray("attachments").getJSONObject(0)
        assertEquals("image", imageAttachment.getString("kind"))
        assertFalse(imageAttachment.getString("id").startsWith("local-"))

        // The recipient must see it in a normal history fetch.
        val opened = JSONObject(b.raw("chat.open", mapOf("conversationId" to conversationId, "limit" to 20)))
        val seen = opened.getJSONArray("messages")
        assertTrue(
            "recipient did not receive the image message",
            (0 until seen.length()).any { seen.getJSONObject(it).getString("id") == imageId },
        )

        // Voice: file:// pick with the same name/mime the recorder produces.
        val voice = file("voice.m4a", ByteArray(16_000) { (it % 251).toByte() })
        val voiceMessage = JSONObject(
            a.raw(
                "message.upload",
                mapOf(
                    "conversationId" to conversationId,
                    "path" to voice.absolutePath,
                    "filename" to voice.name,
                    "mime" to "audio/mp4",
                    "kind" to "audio",
                    "caption" to "",
                    "clientId" to UUID.randomUUID().toString(),
                ),
            ),
        )
        assertEquals("audio", voiceMessage.getString("type"))
        val voiceAttachment = voiceMessage.getJSONArray("attachments").getJSONObject(0)
        assertEquals("audio", voiceAttachment.getString("kind"))
        assertEquals("audio/mp4", voiceAttachment.getString("mime"))

        // Multiple attachments in one bubble.
        val one = file("one.png", png)
        val two = file("two.png", png)
        val multi = sendMany(a, conversationId, attachments(one to "image/png", two to "image/png"))
        assertEquals(2, multi.getJSONArray("attachments").length())
        val multiId = multi.getString("id")
        val reopened = JSONObject(b.raw("chat.open", mapOf("conversationId" to conversationId, "limit" to 20)))
        val messages = reopened.getJSONArray("messages")
        val multiSeen = (0 until messages.length())
            .map { messages.getJSONObject(it) }
            .first { it.getString("id") == multiId }
        assertEquals(2, multiSeen.getJSONArray("attachments").length())

        // The legacy async/event path that produced client-only bubbles before.
        // Use the core that collects events (B) so JNI delivery is tested too.
        val uploadId = UUID.randomUUID().toString()
        val asyncPhoto = file("async.png", png)
        b.raw(
            "message.uploadMany",
            mapOf(
                "conversationId" to conversationId,
                "clientId" to UUID.randomUUID().toString(),
                "caption" to "",
                "replyTo" to null,
                "uploadId" to uploadId,
                "attachments" to attachments(asyncPhoto to "image/png"),
            ),
        )
        val deadline = System.currentTimeMillis() + 120_000
        var finished = false
        while (System.currentTimeMillis() < deadline && !finished) {
            finished = events.any { event ->
                val parsed = runCatching { JSONObject(event) }.getOrNull()
                val data = parsed?.optJSONObject("data")
                (parsed?.optString("event") == "upload.finished" ||
                    parsed?.optString("event") == "upload.failed") &&
                    data?.optString("uploadId") == uploadId
            }
            if (!finished) Thread.sleep(500)
        }
        assertTrue(
            "Android never received upload.finished/upload.failed for the async path: $events",
            finished,
        )
    }

    @After
    fun closeCores() {
        cores.forEach { runCatching { it.close() } }
        cores.clear()
    }
}
