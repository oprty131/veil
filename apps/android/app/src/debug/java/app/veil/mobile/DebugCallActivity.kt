package app.veil.mobile

import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import app.veil.mobile.ui.CallDemoScreen
import app.veil.mobile.ui.CallSettingsDemoScreen
import app.veil.mobile.ui.theme.VeilTheme

/**
 * Debug-only screenshot harness. It renders the same call components as the
 * real overlay with a deterministic fixture, so the emulator can verify the
 * Discord reference layout even when a real media server call is unavailable.
 */
class DebugCallActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val expanded = intent.getBooleanExtra("expanded", false)
        val voicePage = intent.getIntExtra("voicePage", 0)
        setContent {
            VeilTheme {
                if (voicePage > 0) {
                    CallSettingsDemoScreen(page = voicePage)
                } else {
                    CallDemoScreen(expanded = expanded)
                }
            }
        }
    }
}
