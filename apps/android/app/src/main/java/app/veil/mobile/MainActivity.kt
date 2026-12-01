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

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge(
            statusBarStyle = SystemBarStyle.dark(Color.TRANSPARENT),
            navigationBarStyle = SystemBarStyle.dark(Color.TRANSPARENT),
        )
        val model: AppModel = (application as VeilApplication).model
        setContent {
            VeilTheme {
                VeilRoot(model)
            }
        }
    }
}
