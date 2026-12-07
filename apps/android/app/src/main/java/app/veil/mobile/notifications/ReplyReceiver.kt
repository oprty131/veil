package app.veil.mobile.notifications

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import androidx.core.app.NotificationManagerCompat
import app.veil.mobile.data.SessionStore
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import java.util.UUID

/**
 * Sends a text reply typed straight into a notification without opening the
 * app. The access token may have expired while Veil was in the background, so
 * a 401 transparently refreshes the session once and retries. This path never
 * marks the user online and never marks the conversation as read.
 */
class ReplyReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val results = androidx.core.app.RemoteInput.getResultsFromIntent(intent)
        val text = results?.getCharSequence("text")?.toString()?.trim().orEmpty()
        val conversationId = intent.getStringExtra("conversationId")
        val messageId = intent.getStringExtra("messageId")
        if (text.isEmpty() || conversationId.isNullOrBlank()) return
        val appContext = context.applicationContext
        val pending = goAsync()
        Thread {
            try {
                val store = SessionStore(appContext)
                var session = store.loadSession() ?: return@Thread
                var status = post(session.baseURL, session.accessToken, conversationId, text)
                if (status == 401) {
                    val refreshed = refresh(session.baseURL, session.refreshToken, session.deviceId)
                    if (refreshed != null) {
                        session = session.copy(accessToken = refreshed)
                        store.saveSession(session)
                        status = post(session.baseURL, session.accessToken, conversationId, text)
                    }
                }
                if (status in 200..299 && !messageId.isNullOrBlank()) {
                    NotificationManagerCompat.from(appContext).cancel(("msg-" + messageId).hashCode())
                }
            } catch (_: Throwable) {
                // The draft is not lost: the notification remains and the user
                // can retry. Do not surface a background error dialog.
            } finally {
                pending.finish()
            }
        }.start()
    }

    private fun post(baseURL: String, token: String, conversationId: String, text: String): Int {
        val connection = (URL("${baseURL.trimEnd('/')}/v1/conversations/$conversationId/messages")
            .openConnection() as HttpURLConnection).apply {
            requestMethod = "POST"
            connectTimeout = 10_000
            readTimeout = 15_000
            doOutput = true
            setRequestProperty("content-type", "application/json")
            setRequestProperty("authorization", "Bearer $token")
        }
        val body = JSONObject()
            .put("clientId", UUID.randomUUID().toString())
            .put("type", "text")
            .put("body", JSONObject().put("text", text))
        return try {
            connection.outputStream.use { it.write(body.toString().toByteArray()) }
            connection.responseCode
        } finally {
            connection.disconnect()
        }
    }

    private fun refresh(baseURL: String, refreshToken: String, deviceId: String): String? {
        val connection = (URL("${baseURL.trimEnd('/')}/v1/auth/refresh")
            .openConnection() as HttpURLConnection).apply {
            requestMethod = "POST"
            connectTimeout = 10_000
            readTimeout = 15_000
            doOutput = true
            setRequestProperty("content-type", "application/json")
        }
        val body = JSONObject()
            .put("refreshToken", refreshToken)
            .put("deviceId", deviceId)
        return try {
            connection.outputStream.use { it.write(body.toString().toByteArray()) }
            if (connection.responseCode !in 200..299) return null
            val raw = connection.inputStream.bufferedReader().use { it.readText() }
            JSONObject(raw).optString("accessToken").takeIf { it.isNotBlank() }
        } finally {
            connection.disconnect()
        }
    }
}
