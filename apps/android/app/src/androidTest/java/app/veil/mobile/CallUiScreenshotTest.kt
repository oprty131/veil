package app.veil.mobile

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
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import androidx.test.uiautomator.By
import androidx.test.uiautomator.UiDevice
import androidx.test.uiautomator.Until
import org.junit.Assume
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

    @Test(timeout = 480_000)
    fun callSheetScreenshots() {
        val username = args.getString("username")
        val password = args.getString("password")
        val peerName = args.getString("peerName")
        val bToken = args.getString("bToken")
        val conversationId = args.getString("conversationId")
        val message = args.getString("notificationText") ?: ("notification check " + System.currentTimeMillis())
        // The emulator workflow has no production test credentials. Skip the
        // real-call screenshot pass instead of failing the deterministic suite;
        // when the four instrumentation arguments are supplied it runs in full.
        Assume.assumeTrue(
            "call screenshot credentials are not configured",
            !username.isNullOrBlank() && !password.isNullOrBlank() && !peerName.isNullOrBlank(),
        )
        val user = username!!
        val pass = password!!
        val peer = peerName!!

        // connectedAndroidTest may reinstall the APK after the workflow's
        // pm-grant step. Granting here makes the call and push paths immune to
        // install order.
        device.executeShellCommand("pm grant app.veil.mobile android.permission.RECORD_AUDIO")
        device.executeShellCommand("pm grant app.veil.mobile android.permission.CAMERA")
        device.executeShellCommand("pm grant app.veil.mobile android.permission.POST_NOTIFICATIONS")
        // Instrumentation runs inside the app process, so the real preference
        // path can be enabled without driving the settings sheet. This makes
        // the push-delivery assertion below test the actual notification
        // pipeline instead of an unset default.
        val app = InstrumentationRegistry.getInstrumentation().targetContext.applicationContext
            as app.veil.mobile.VeilApplication
        app.model.changeNotifyMessages(true)

        compose.waitUntil(60_000) {
            compose.onAllNodes(hasSetTextAction()).fetchSemanticsNodes().size >= 2
        }
        val fields = compose.onAllNodes(hasSetTextAction())
        fields[0].performTextInput(user)
        fields[1].performTextInput(pass)
        compose.onNodeWithText("Log in").performClick()

        waitText(peer, 90_000)
        compose.onAllNodesWithText(peer)[0].performClick()

        compose.waitUntil(30_000) {
            compose.onAllNodesWithContentDescription("Voice call").fetchSemanticsNodes().isNotEmpty()
        }
        compose.onNodeWithContentDescription("Voice call").performClick()
        waitText("Start a voice call", 10_000)
        compose.onNodeWithText("Start call").performClick()
        compose.waitUntil(45_000) {
            compose.onAllNodesWithText("Ringing…", useUnmergedTree = true).fetchSemanticsNodes().isNotEmpty() ||
                compose.onAllNodesWithText("Ringing...", useUnmergedTree = true).fetchSemanticsNodes().isNotEmpty()
        }
        // The reference screenshots show the muted state; the red badge and
        // white mic button are part of the layout being compared.
        compose.onNodeWithContentDescription("Mute microphone").performClick()
        Thread.sleep(400)
        shot("01-call-collapsed.png")

        // The participants button in the header expands the same sheet. Using
        // it here keeps the screenshot test deterministic while the normal
        // user path remains the drag handle.
        compose.onNodeWithContentDescription("Participants").performClick()
        waitText("Deafen", 15_000)
        shot("02-call-menu.png")

        compose.onNodeWithTag("call-voice-settings").performScrollTo().performClick()
        waitText("Input", 15_000)
        shot("03-voice-settings.png")

        compose.onNodeWithText("Echo Cancellation").performScrollTo()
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
        // path that was missing `sendPush` on the REST route and also the
        // local-socket fallback when the process is still alive.
        if (!bToken.isNullOrBlank() && !conversationId.isNullOrBlank()) {
            compose.waitUntil(60_000) {
                app.model.pushStatus.startsWith("FCM registered") ||
                    app.model.pushStatus.startsWith("Push registration failed") ||
                    app.model.pushStatus.startsWith("FCM unavailable")
            }
            check(app.model.pushStatus.startsWith("FCM registered")) {
                "Android push registration failed: ${app.model.pushStatus}"
            }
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
            // Tapping the notification must bring the app forward on the
            // conversation that owns the message, not merely launch the app.
            device.findObject(By.textContains(message))?.click()
            device.wait(Until.hasObject(By.pkg("app.veil.mobile")), 15_000)
            compose.waitUntil(15_000) {
                compose.onAllNodesWithText(message, useUnmergedTree = true)
                    .fetchSemanticsNodes().isNotEmpty()
            }
            device.pressBack()
        }
    }
}
