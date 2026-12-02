package app.veil.mobile

import android.app.Application
import app.veil.mobile.data.AppModel
import com.google.firebase.FirebaseApp

/**
 * Process-wide owner of [AppModel].
 *
 * The model used to live in the Activity's ViewModelStore, so dismissing the
 * task tore down the realtime client and background notifications stopped.
 * Keeping one instance for the process lets the call and realtime foreground
 * services continue delivering while no activity is alive.
 */
class VeilApplication : Application() {
    lateinit var model: AppModel
        private set

    /** Set by MainActivity between onStart and onStop. */
    @Volatile var isForeground = false

    override fun onCreate() {
        super.onCreate()
        val previousHandler = Thread.getDefaultUncaughtExceptionHandler()
        Thread.setDefaultUncaughtExceptionHandler { thread, error ->
            runCatching {
                java.io.File(filesDir, "last_crash.txt").writeText(
                    "Veil crash at " + java.util.Date().toString() + "\n" +
                        android.util.Log.getStackTraceString(error) + "\n",
                )
                getSharedPreferences("veil-settings", MODE_PRIVATE)
                    .edit().putBoolean("crash.uploaded", false).apply()
            }
            if (previousHandler != null) {
                previousHandler.uncaughtException(thread, error)
            } else {
                android.os.Process.killProcess(android.os.Process.myPid())
            }
        }
        // Explicit initialization is a safety net for OEMs/build types where
        // the generated FirebaseInitProvider did not run; without this the
        // FCM token request throws and Android never registers a push token.
        runCatching { FirebaseApp.initializeApp(this) }
        uploadCrashLog()
        model = AppModel(this)
    }

    /**
     * Send the previous crash once, before the user has to find Settings. The
     * local copy stays so the in-app "Share log" dialog still works.
     */
    private fun uploadCrashLog() {
        val file = java.io.File(filesDir, "last_crash.txt")
        if (!file.exists()) return
        val settings = getSharedPreferences("veil-settings", MODE_PRIVATE)
        if (settings.getBoolean("crash.uploaded", false)) return
        val stack = runCatching { file.readText() }.getOrNull()?.takeIf { it.isNotBlank() } ?: return
        Thread {
            runCatching {
                val connection = (java.net.URL("https://api.peeky.cc/v1/crash").openConnection() as java.net.HttpURLConnection).apply {
                    requestMethod = "POST"
                    connectTimeout = 10_000
                    readTimeout = 15_000
                    doOutput = true
                    setRequestProperty("content-type", "application/json")
                }
                val body = org.json.JSONObject()
                    .put("platform", "android")
                    .put("version", BuildConfig.VERSION_NAME)
                    .put("build", BuildConfig.VERSION_CODE)
                    .put("device", android.os.Build.MANUFACTURER + " " + android.os.Build.MODEL)
                    .put("sdk", android.os.Build.VERSION.SDK_INT)
                    .put("stack", stack)
                connection.outputStream.use { it.write(body.toString().toByteArray()) }
                if (connection.responseCode in 200..299) {
                    settings.edit().putBoolean("crash.uploaded", true).apply()
                }
                connection.disconnect()
            }
        }.start()
    }
}
