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
        model = AppModel(this)
    }
}
