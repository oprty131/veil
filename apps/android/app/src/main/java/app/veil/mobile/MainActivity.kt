package app.veil.mobile

import android.graphics.Color
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.SystemBarStyle
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import app.veil.mobile.data.AppModel
import app.veil.mobile.ui.VeilRoot
import app.veil.mobile.ui.theme.VeilTheme
import app.veil.mobile.core.VeilLog

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge(
            statusBarStyle = SystemBarStyle.dark(Color.TRANSPARENT),
            navigationBarStyle = SystemBarStyle.dark(Color.TRANSPARENT),
        )
        val model: AppModel = (application as VeilApplication).model
        openFromNotification(model, intent)
        setContent {
            VeilTheme {
                VeilRoot(model)
            }
        }
    }

    override fun onStart() {
        super.onStart()
        VeilLog.d("activity.onStart")
        val app = application as VeilApplication
        app.isForeground = true
        app.model.setAppForeground(true)
        app.model.refreshActiveCall()
    }

    override fun onStop() {
        VeilLog.d("activity.onStop")
        val app = application as VeilApplication
        app.isForeground = false
        app.model.setAppForeground(false)
        super.onStop()
    }

    override fun onNewIntent(intent: android.content.Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        openFromNotification((application as VeilApplication).model, intent)
    }

    private fun openFromNotification(model: AppModel, intent: android.content.Intent?) {
        val conversationId = intent?.getStringExtra("conversationId")?.takeIf { it.isNotBlank() } ?: return
        VeilLog.d("activity.openConversation", "id" to conversationId)
        intent.removeExtra("conversationId")
        model.openConversation(conversationId)
        // A call notification can be tapped while the process is already
        // alive; the active-call recovery path lives in onStart, which does
        // not run for a singleTask onNewIntent.
        model.refreshActiveCall()
    }
}
