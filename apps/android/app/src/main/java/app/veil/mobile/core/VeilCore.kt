package app.veil.mobile.core

import androidx.annotation.Keep
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.decodeFromJsonElement
import org.json.JSONObject
import java.io.Closeable
import java.util.UUID

class CoreException(val code: String, override val message: String) : Exception(message)

/** Thin JNI wrapper around the shared Rust core. Commands block; call them off the main thread. */
class VeilCore private constructor(private var handle: Long) : Closeable {
    private var callback: Callback? = null

    companion object {
        init { System.loadLibrary("veil_core") }

        fun create(appDir: String, onEvent: (String) -> Unit): VeilCore {
            val cb = Callback(onEvent)
            val nativeHandle = nativeCreate(appDir, cb)
            if (nativeHandle == 0L) throw IllegalStateException("Could not start the Veil core")
            return VeilCore(nativeHandle).also { it.callback = cb }
        }

        @JvmStatic private external fun nativeCreate(appDir: String, callback: Any): Long
        @JvmStatic private external fun nativeCommand(handle: Long, request: String): String?
        @JvmStatic private external fun nativeDestroy(handle: Long)

        @PublishedApi
        internal val codec = Json {
            ignoreUnknownKeys = true
            explicitNulls = false
            isLenient = true
        }
    }

    private class Callback(private val block: (String) -> Unit) {
        @Keep
        fun onEvent(json: String) {
            runCatching { block(json) }
        }
    }

    @Synchronized
    fun commandJson(command: String, args: JSONObject): String {
        check(handle != 0L) { "Veil core is closed" }
        val request = JSONObject()
            .put("id", UUID.randomUUID().toString())
            .put("cmd", command)
            .put("args", args)
        val text = nativeCommand(handle, request.toString())
            ?: throw CoreException("core", "The native core did not respond")
        val response = JSONObject(text)
        if (!response.optBoolean("ok", false)) {
            val error = response.optJSONObject("error")
            throw CoreException(
                error?.optString("code").orEmpty().ifEmpty { "unknown" },
                error?.optString("message").orEmpty().ifEmpty { "Something went wrong" },
            )
        }
        return response.opt("data")?.toString() ?: "null"
    }

    fun raw(command: String, args: Map<String, Any?> = emptyMap()): String {
        return commandJson(command, JSONObject(args))
    }

    fun json(command: String, args: Map<String, Any?> = emptyMap()): JsonElement {
        return Json.parseToJsonElement(raw(command, args))
    }

    inline fun <reified T> send(command: String, args: Map<String, Any?> = emptyMap()): T {
        return codec.decodeFromJsonElement(json(command, args))
    }

    inline fun <reified T> sendJson(command: String, args: JSONObject): T {
        return codec.decodeFromJsonElement(Json.parseToJsonElement(commandJson(command, args)))
    }


    @Synchronized
    override fun close() {
        if (handle != 0L) {
            nativeDestroy(handle)
            handle = 0L
        }
        callback = null
    }
}
