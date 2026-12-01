package app.veil.mobile.notifications

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import app.veil.mobile.data.SessionStore
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import java.util.UUID

/** Sends a text reply typed straight into the notification banner. */
class ReplyReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val results = androidx.core.app.RemoteInput.getResultsFromIntent(intent)
        val text = results?.getCharSequence("text")?.toString()?.trim().orEmpty()
        val conversationId = intent.getStringExtra("conversationId")
        if (text.isEmpty() || conversationId.isNullOrBlank()) return
        val session = SessionStore(context).loadSession() ?: return
        val pending = goAsync()
        Thread {
            try {
                val connection = (URL("${session.baseURL.trimEnd('/')}/v1/conversations/$conversationId/messages")
                    .openConnection() as HttpURLConnection).apply {
                    requestMethod = "POST"
                    connectTimeout = 10_000
                    readTimeout = 15_000
                    doOutput = true
                    setRequestProperty("content-type", "application/json")
                    setRequestProperty("authorization", "Bearer ${session.accessToken}")
                }
                val body = JSONObject()
                    .put("clientId", UUID.randomUUID().toString())
                    .put("type", "text")
                    .put("body", JSONObject().put("text", text))
                connection.outputStream.use { it.write(body.toString().toByteArray()) }
                connection.responseCode
                connection.disconnect()
            } catch (_: Throwable) {
                // The app still shows the message if the user opens it; a failed
                // background reply is deliberately silent.
            } finally {
                pending.finish()
            }
        }.start()
    }
}
