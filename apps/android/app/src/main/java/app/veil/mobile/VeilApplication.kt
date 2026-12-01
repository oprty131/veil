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
        // Explicit initialization is a safety net for OEMs/build types where
        // the generated FirebaseInitProvider did not run; without this the
        // FCM token request throws and Android never registers a push token.
        runCatching { FirebaseApp.initializeApp(this) }
        model = AppModel(this)
    }
}
