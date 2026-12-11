package app.veil.mobile.core

import android.util.Log
import app.veil.mobile.BuildConfig

/**
 * One filterable log tag for every call, media, push and notification branch.
 *
 * `adb logcat -s Veil` should be enough to diagnose a field report without
 * asking the user to reproduce with a special build. Values are intentionally
 * small: ids, booleans, counts and state names, never message bodies or tokens.
 */
object VeilLog {
    const val TAG = "Veil"

    /** Verbose logs ship only in the diagnostic build. Warnings/errors stay. */
    private val verbose: Boolean = BuildConfig.VEIL_VERBOSE_LOGS

    fun d(event: String, vararg values: Pair<String, Any?>) {
        if (verbose) Log.d(TAG, line(event, values))
    }

    fun w(event: String, vararg values: Pair<String, Any?>) {
        Log.w(TAG, line(event, values))
    }

    fun e(event: String, error: Throwable? = null, vararg values: Pair<String, Any?>) {
        Log.e(TAG, line(event, values), error)
    }

    private fun line(event: String, values: Array<out Pair<String, Any?>>): String {
        if (values.isEmpty()) return event
        return buildString {
            append(event)
            for ((key, value) in values) {
                append(' ')
                append(key)
                append('=')
                append(value)
            }
        }
    }
}
