package app.veil.mobile.data

import android.content.Context
import android.content.SharedPreferences
import android.os.Build
import android.provider.Settings
import android.util.Log
import androidx.security.crypto.EncryptedSharedPreferences
import androidx.security.crypto.MasterKey
import app.veil.mobile.core.Device
import app.veil.mobile.core.ServerSession
import kotlinx.serialization.decodeFromString
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import java.util.UUID

class SessionStore(context: Context) {
    private val app = context.applicationContext
    private val json = Json { ignoreUnknownKeys = true; encodeDefaults = true }
    private val prefs: SharedPreferences = try {
        val masterKey = MasterKey.Builder(app)
            .setKeyScheme(MasterKey.KeyScheme.AES256_GCM)
            .build()
        EncryptedSharedPreferences.create(
            app,
            "veil_secure",
            masterKey,
            EncryptedSharedPreferences.PrefKeyEncryptionScheme.AES256_SIV,
            EncryptedSharedPreferences.PrefValueEncryptionScheme.AES256_GCM,
        )
    } catch (error: Throwable) {
        Log.w("VeilSession", "Encrypted storage unavailable; using app-private preferences", error)
        app.getSharedPreferences("veil_fallback", Context.MODE_PRIVATE)
    }

    fun loadSession(): ServerSession? {
        val value = prefs.getString("session", null) ?: return null
        return runCatching { json.decodeFromString<ServerSession>(value) }.getOrNull()
    }

    fun saveSession(session: ServerSession?) {
        prefs.edit().apply {
            if (session == null) remove("session") else putString("session", json.encodeToString(session))
        }.apply()
    }

    var serverUrl: String
        get() = prefs.getString("server_url", null)
            ?.takeIf { it.isNotBlank() && !it.contains("localhost") && !it.contains("10.0.2.2") }
            ?: DEFAULT_SERVER
        set(value) = prefs.edit().putString("server_url", value).apply()

    fun device(): Device {
        prefs.getString("device", null)?.let {
            runCatching { json.decodeFromString<Device>(it) }.getOrNull()?.let { return it }
        }
        val name = listOf(Build.MANUFACTURER, Build.MODEL)
            .filter { it.isNotBlank() }
            .joinToString(" ")
            .replaceFirstChar { it.uppercase() }
        val id = runCatching {
            Settings.Secure.getString(app.contentResolver, Settings.Secure.ANDROID_ID)
        }.getOrNull()?.takeIf { it.isNotBlank() }
            ?: UUID.randomUUID().toString()
        val device = Device(id = UUID.nameUUIDFromBytes(id.toByteArray()).toString(), name = name.ifBlank { "Android" }, platform = "android")
        prefs.edit().putString("device", json.encodeToString(device)).apply()
        return device
    }

    fun clearSession() = saveSession(null)

    companion object {
        // Cloudflare edge, the same host media loads from. The old
        // *.instabox.tech address sits on raw AWS IPs and is unreachable or
        // throttled on many mobile networks, which broke every API call and
        // upload while images (Cloudflare) kept working.
        const val DEFAULT_SERVER = "https://media.peeky.cc/api"
    }
}
