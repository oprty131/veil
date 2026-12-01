package app.veil.mobile

import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onAllNodesWithText
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import app.veil.mobile.core.Attachment
import app.veil.mobile.data.AppModel
import app.veil.mobile.ui.AttachmentView
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/**
 * An expired/broken media URL must leave the loading state instead of spinning
 * forever. The view either shows Coil's error state or its 45 s stall fallback;
 * both render "Tap to reload".
 */
@RunWith(AndroidJUnit4::class)
class ImageLoadingInstrumentedTest {
    @get:Rule
    val compose = createComposeRule()

    @Test(timeout = 120_000)
    fun expiredImageUrlShowsRetryInsteadOfSpinner() {
        val model = AppModel(ApplicationProvider.getApplicationContext<android.app.Application>())
        val attachment = Attachment(
            id = "11111111-1111-1111-1111-111111111111",
            kind = "image",
            filename = "missing.png",
            mime = "image/png",
            bytes = 1,
            width = 800,
            height = 600,
            durationMs = null,
            url = "https://api.peeky.cc/m/11111111-1111-1111-1111-111111111111?e=1&s=invalid",
            sha256 = null,
        )
        compose.setContent {
            AttachmentView(attachment, model)
        }
        // 404/403 from the edge should surface Coil's Error state immediately;
        // allow extra time for the 45 s stall fallback on a very slow network.
        compose.waitUntil(60_000) {
            compose.onAllNodesWithText("Tap to reload").fetchSemanticsNodes().isNotEmpty()
        }
    }
}
