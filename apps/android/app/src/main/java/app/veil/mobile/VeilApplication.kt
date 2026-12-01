package app.veil.mobile

import android.app.Application
import app.veil.mobile.data.AppModel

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

    override fun onCreate() {
        super.onCreate()
        model = AppModel(this)
    }
}
