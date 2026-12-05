package app.veil.mobile

import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onRoot
import com.github.takahirom.roborazzi.captureRoboImage
import app.veil.mobile.ui.CallDemoScreen
import app.veil.mobile.ui.CallLogDemoScreen
import app.veil.mobile.ui.CallSettingsDemoScreen
import app.veil.mobile.ui.StartCallDemoScreen
import app.veil.mobile.ui.theme.VeilTheme
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [35], qualifiers = "w360dp-h640dp-xhdpi", application = android.app.Application::class)
class CallSheetScreenshotTest {
    @get:Rule
    val compose = createComposeRule()

    private fun capture(name: String, content: @androidx.compose.runtime.Composable () -> Unit) {
        compose.setContent { VeilTheme { content() } }
        compose.waitForIdle()
        compose.mainClock.advanceTimeBy(2_000)
        compose.waitForIdle()
        val out = java.io.File("build/call-screenshots").apply { mkdirs() }
        println("VEIL_SCREENSHOT " + java.io.File(out, name).absolutePath)
        compose.onRoot().captureRoboImage(java.io.File(out, name).absolutePath)
    }

    @Test(timeout = 120_000)
    fun ringingCall() = capture("01-call-ringing.png") {
        CallDemoScreen(connected = true, elapsedSeconds = 3, remoteJoined = false)
    }

    @Test(timeout = 120_000)
    fun expandedMenu() = capture("02-call-menu.png") {
        CallDemoScreen(expanded = true, connected = true, elapsedSeconds = 84, remoteJoined = true)
    }

    @Test(timeout = 120_000)
    fun aloneInCall() = capture("03-call-alone.png") {
        CallDemoScreen(connected = true, elapsedSeconds = 16, remoteJoined = false)
    }

    @Test(timeout = 120_000)
    fun connectedCall() = capture("04-call-connected.png") {
        CallDemoScreen(connected = true, elapsedSeconds = 84, remoteJoined = true)
    }

    @Test(timeout = 120_000)
    fun startCallPrompt() = capture("05-start-call-prompt.png") { StartCallDemoScreen() }

    @Test(timeout = 120_000)
    fun callLog() = capture("06-call-log.png") { CallLogDemoScreen() }

    @Test(timeout = 120_000)
    fun voiceSettings() = capture("07-voice-settings.png") { CallSettingsDemoScreen(page = 1) }

    @Test(timeout = 120_000)
    fun voiceSettingsScrolled() = capture("08-voice-settings-scrolled.png") { CallSettingsDemoScreen(page = 2) }
}
