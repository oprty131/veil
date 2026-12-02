package app.veil.mobile

import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onAllNodesWithContentDescription
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.onRoot
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performTextInput
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.swipe
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import androidx.test.uiautomator.By
import androidx.test.uiautomator.UiDevice
import androidx.test.uiautomator.Until
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File

/**
 * Drives the real app against production, starts a real 1:1 call, and captures
 * every call-sheet state. The screenshots are compared against the Discord
 * reference images before a build is published.
 */
@RunWith(AndroidJUnit4::class)
class CallUiScreenshotTest {
    @get:Rule
    val compose = createAndroidComposeRule<MainActivity>()

    private val args = InstrumentationRegistry.getArguments()
    private val device = UiDevice.getInstance(InstrumentationRegistry.getInstrumentation())

    private fun shot(name: String) {
        compose.waitForIdle()
        Thread.sleep(350)
        val dir = File(
            InstrumentationRegistry.getInstrumentation().targetContext.getExternalFilesDir(null),
            "screenshots",
        ).apply { mkdirs() }
        val ok = device.takeScreenshot(File(dir, name))
        check(ok) { "Could not capture $name" }
    }

    private fun waitText(text: String, timeout: Long = 30_000) {
        compose.waitUntil(timeout) {
            compose.onAllNodesWithText(text, useUnmergedTree = true).fetchSemanticsNodes().isNotEmpty()
        }
    }

    @Test
    fun callSheetScreenshots() {
        // connectedAndroidTest may reinstall the APK after the workflow's
        // pm-grant step. Granting here makes the call and push paths immune to
        // install order.
        device.executeShellCommand("pm grant app.veil.mobile android.permission.RECORD_AUDIO")
        device.executeShellCommand("pm grant app.veil.mobile android.permission.CAMERA")
        device.executeShellCommand("pm grant app.veil.mobile android.permission.POST_NOTIFICATIONS")

        val username = args.getString("username") ?: error("username argument is required")
        val password = args.getString("password") ?: error("password argument is required")
        val peerName = args.getString("peerName") ?: error("peerName argument is required")

        compose.waitUntil(60_000) {
            compose.onAllNodes(hasSetTextAction()).fetchSemanticsNodes().size >= 2
        }
        val fields = compose.onAllNodes(hasSetTextAction())
        fields[0].performTextInput(username)
        fields[1].performTextInput(password)
        compose.onNodeWithText("Log in").performClick()

        waitText(peerName, 90_000)
        compose.onAllNodesWithText(peerName, useUnmergedTree = true)[0].performClick()

        compose.waitUntil(30_000) {
            compose.onAllNodesWithContentDescription("Voice call").fetchSemanticsNodes().isNotEmpty()
        }
        compose.onNodeWithContentDescription("Voice call").performClick()
        waitText("Ringing...", 45_000)
        shot("01-call-collapsed.png")

        // Drag the handle itself. Starting on the list area scrolls the menu
        // instead of expanding the sheet, which made the old test flaky.
        compose.onNodeWithTag("call-drag-handle").performTouchInput {
            swipe(
                start = center,
                end = center + Offset(0f, -720f),
                durationMillis = 650,
            )
        }
        waitText("Share Your Screen", 15_000)
        shot("02-call-menu.png")

        compose.onNodeWithText("Voice Settings").performScrollTo().performClick()
        waitText("INPUT", 15_000)
        shot("03-voice-settings.png")

        compose.onNodeWithText("Voice Processing").performScrollTo().performClick()
        waitText("Echo Cancellation", 15_000)
        shot("04-voice-processing.png")

        // Close the settings sheet, then hang up so the test does not leave a
        // real ringing call behind.
        Thread.sleep(500)
        device.pressBack()
        Thread.sleep(900)
        runCatching {
            compose.onNodeWithContentDescription("End call").performClick()
        }
        Thread.sleep(800)

        // End-to-end push check: background the real app, have the peer send a
        // REST message, and wait for Android's notification shade. This is the
        // path that was missing `sendPush` on the REST route.
        val bToken = args.getString("bToken")
        val conversationId = args.getString("conversationId")
        val message = args.getString("notificationText") ?: "notification check"
        if (!bToken.isNullOrBlank() && !conversationId.isNullOrBlank()) {
            device.pressHome()
            Thread.sleep(8_000)
            val url = java.net.URL("https://api.peeky.cc/v1/conversations/$conversationId/messages")
            val connection = url.openConnection() as java.net.HttpURLConnection
            connection.requestMethod = "POST"
            connection.setRequestProperty("content-type", "application/json")
            connection.setRequestProperty("authorization", "Bearer $bToken")
            connection.doOutput = true
            val payload = """{"clientId":"ci-${System.currentTimeMillis()}","type":"text","body":{"text":"$message"}}"""
            connection.outputStream.use { it.write(payload.toByteArray()) }
            val status = connection.responseCode
            connection.disconnect()
            check(status in 200..299) { "Peer message failed with HTTP $status" }
            Thread.sleep(12_000)
            device.openNotification()
            val arrived = device.wait(Until.hasObject(By.textContains(message)), 30_000)
            shot("05-android-notification.png")
            check(arrived) { "Push notification did not appear in the shade" }
            device.pressBack()
        }
    }
}
