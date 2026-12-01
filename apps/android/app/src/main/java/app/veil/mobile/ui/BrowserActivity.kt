package app.veil.mobile.ui

import android.annotation.SuppressLint
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.net.Uri
import android.os.Bundle
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.activity.ComponentActivity
import androidx.activity.compose.BackHandler
import androidx.activity.compose.setContent
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.KeyboardArrowLeft
import androidx.compose.material.icons.outlined.OpenInNew
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import app.veil.mobile.ui.theme.VeilBackdrop
import app.veil.mobile.ui.theme.VeilBorder
import app.veil.mobile.ui.theme.VeilMuted
import app.veil.mobile.ui.theme.VeilPanel
import app.veil.mobile.ui.theme.VeilText
import app.veil.mobile.ui.theme.VeilViolet
import java.net.URI

/**
 * Veil's own in-app browser (WKWebView equivalent on Apple): no external
 * browser hand-off, no Chrome Custom Tabs. Used for every tappable URL.
 */
class BrowserActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val url = intent.getStringExtra(EXTRA_URL) ?: run { finish(); return }
        setContent { VeilBrowser(url) }
    }

    companion object {
        const val EXTRA_URL = "url"

        fun open(context: Context, url: String) {
            context.startActivity(
                Intent(context, BrowserActivity::class.java)
                    .putExtra(EXTRA_URL, url)
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
            )
        }
    }
}

@SuppressLint("SetJavaScriptEnabled")
@Composable
private fun VeilBrowser(url: String) {
    var webView by remember { mutableStateOf<WebView?>(null) }
    var title by remember { mutableStateOf<String?>(null) }
    var progress by remember { mutableStateOf(0.08f) }
    var canGoBack by remember { mutableStateOf(false) }
    val context = androidx.compose.ui.platform.LocalContext.current
    val host = runCatching { URI(url).host }.getOrNull() ?: url

    BackHandler { if (canGoBack) webView?.goBack() else (context as? ComponentActivity)?.finish() }

    Column(Modifier.fillMaxSize().background(VeilBackdrop)) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .background(VeilPanel)
                .statusBarsPadding()
                .padding(horizontal = 6.dp, vertical = 6.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(4.dp),
        ) {
            IconButton(onClick = { if (canGoBack) webView?.goBack() else (context as? ComponentActivity)?.finish() }) {
                Icon(Icons.Filled.KeyboardArrowLeft, contentDescription = "Back", tint = VeilText)
            }
            Column(Modifier.weight(1f)) {
                Text(title ?: host, color = VeilText, fontSize = 12.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                Text(host, color = VeilMuted, fontSize = 9.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
            IconButton(onClick = {
                val target = webView?.url ?: url
                runCatching {
                    context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(target)))
                }
            }) {
                Icon(Icons.Outlined.OpenInNew, contentDescription = "Open in browser", tint = VeilMuted)
            }
            IconButton(onClick = { (context as? ComponentActivity)?.finish() }) {
                Icon(Icons.Filled.Close, contentDescription = "Close browser", tint = VeilMuted)
            }
        }
        if (progress < 1f) {
            LinearProgressIndicator(
                progress = { progress },
                modifier = Modifier.fillMaxWidth(),
                color = VeilViolet,
                trackColor = Color.Transparent,
            )
        }
        AndroidView(
            modifier = Modifier.fillMaxSize(),
            factory = { viewContext ->
                WebView(viewContext).apply {
                    settings.javaScriptEnabled = true
                    settings.domStorageEnabled = true
                    settings.loadWithOverviewMode = true
                    settings.useWideViewPort = true
                    settings.loadsImagesAutomatically = true
                    settings.mediaPlaybackRequiresUserGesture = false
                    settings.mixedContentMode = WebSettings.MIXED_CONTENT_ALWAYS_ALLOW
                    settings.setSupportZoom(true)
                    settings.builtInZoomControls = true
                    settings.displayZoomControls = false
                    webViewClient = object : WebViewClient() {
                        override fun onPageStarted(view: WebView?, url: String?, favicon: Bitmap?) {
                            progress = 0.12f
                            canGoBack = view?.canGoBack() == true
                        }
                        override fun onPageFinished(view: WebView?, url: String?) {
                            progress = 1f
                            canGoBack = view?.canGoBack() == true
                            title = view?.title
                        }
                    }
                    webChromeClient = object : android.webkit.WebChromeClient() {
                        override fun onProgressChanged(view: WebView?, newProgress: Int) {
                            progress = (newProgress / 100f).coerceIn(0.05f, 1f)
                            canGoBack = view?.canGoBack() == true
                        }
                    }
                    loadUrl(url)
                    webView = this
                }
            },
        )
    }
}
