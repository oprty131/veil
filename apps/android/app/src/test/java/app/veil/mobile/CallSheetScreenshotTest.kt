package app.veil.mobile

import android.graphics.Bitmap
import androidx.compose.ui.graphics.asAndroidBitmap
import androidx.compose.ui.test.captureToImage
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onRoot
import app.veil.mobile.ui.CallDemoScreen
import app.veil.mobile.ui.CallSettingsDemoScreen
import app.veil.mobile.ui.theme.VeilTheme
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import java.io.File
import java.io.FileOutputStream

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
        val bitmap = compose.onRoot().captureToImage().asAndroidBitmap()
        val dir = File("build/call-screenshots").apply { mkdirs() }
        FileOutputStream(File(dir, name)).use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
    }

    @Test
    fun collapsedCall() = capture("01-call-collapsed.png") { CallDemoScreen(expanded = false) }

    @Test
    fun expandedMenu() = capture("02-call-menu.png") { CallDemoScreen(expanded = true) }

    @Test
    fun voiceSettings() = capture("03-voice-settings.png") { CallSettingsDemoScreen(page = 1) }

    @Test
    fun voiceProcessing() = capture("04-voice-processing.png") { CallSettingsDemoScreen(page = 2) }
}
