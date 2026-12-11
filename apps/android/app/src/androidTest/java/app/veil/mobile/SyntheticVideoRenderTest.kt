package app.veil.mobile

import android.graphics.BitmapFactory
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import androidx.test.uiautomator.UiDevice
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File

/**
 * Launches the debug-only synthetic video source and proves the production
 * CallVideo composable actually paints the incoming VideoTrack.
 */
@RunWith(AndroidJUnit4::class)
class SyntheticVideoRenderTest {
    @Test(timeout = 120_000)
    fun callVideoRendersLiveSyntheticTrack() {
        val instrumentation = InstrumentationRegistry.getInstrumentation()
        val device = UiDevice.getInstance(instrumentation)
        val scenario = ActivityScenario.launch(SyntheticVideoActivity::class.java)
        try {
            device.waitForIdle()
            // Give the TextureView time to create its EGL surface and receive
            // several frames from the 30 fps synthetic source.
            Thread.sleep(3_000)

            val dir = File(
                instrumentation.targetContext.getExternalFilesDir(null),
                "screenshots",
            ).apply { mkdirs() }
            val screenshot = File(dir, "synthetic-video.png")
            check(device.takeScreenshot(screenshot)) {
                "UiDevice could not capture ${screenshot.absolutePath}"
            }
            android.util.Log.i(
                "SyntheticVideo",
                "screenshot written to ${screenshot.absolutePath} (${screenshot.length()} bytes)",
            )
            // The connected-test task uninstalls the app afterwards, which
            // deletes its external files. Publish a copy through the shell user
            // so the workflow can always pull the exact rendered screen.
            val published = device.executeShellCommand(
                "screencap -p /sdcard/Download/veil-synthetic-video.png",
            )
            android.util.Log.i("SyntheticVideo", "screencap: $published")

            val bitmap = BitmapFactory.decodeFile(screenshot.absolutePath)
            checkNotNull(bitmap) { "Could not decode ${screenshot.absolutePath}" }

            // The 640x360 frame is letterboxed inside a portrait screen. Sample
            // the middle 40% x 10%, which is well inside the rendered frame.
            val left = bitmap.width * 30 / 100
            val right = bitmap.width * 70 / 100
            val top = bitmap.height * 45 / 100
            val bottom = bitmap.height * 55 / 100
            var red = 0L
            var green = 0L
            var blue = 0L
            var samples = 0L
            var y = top
            while (y < bottom) {
                var x = left
                while (x < right) {
                    val pixel = bitmap.getPixel(x, y)
                    red += (pixel shr 16) and 0xFF
                    green += (pixel shr 8) and 0xFF
                    blue += pixel and 0xFF
                    samples++
                    x += 4
                }
                y += 4
            }
            check(samples > 0) { "No center pixels sampled" }
            val meanRed = red.toDouble() / samples
            val meanGreen = green.toDouble() / samples
            val meanBlue = blue.toDouble() / samples
            android.util.Log.i(
                "SyntheticVideo",
                "center means r=$meanRed g=$meanGreen b=$meanBlue samples=$samples " +
                    "screen=${bitmap.width}x${bitmap.height}",
            )
            bitmap.recycle()

            assertTrue(
                "CallVideo center was not green: r=$meanRed g=$meanGreen b=$meanBlue " +
                    "(screenshot ${screenshot.absolutePath})",
                meanGreen > 100.0 && meanGreen > meanRed && meanGreen > meanBlue,
            )
        } finally {
            scenario.close()
        }
    }
}
