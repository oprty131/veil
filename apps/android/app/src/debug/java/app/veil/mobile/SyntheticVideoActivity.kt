package app.veil.mobile

import android.os.Bundle
import android.os.Handler
import android.os.HandlerThread
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import app.veil.mobile.ui.CallVideo
import app.veil.mobile.ui.theme.VeilTheme
import livekit.org.webrtc.DefaultVideoDecoderFactory
import livekit.org.webrtc.DefaultVideoEncoderFactory
import livekit.org.webrtc.EglBase
import livekit.org.webrtc.EglThread
import livekit.org.webrtc.JavaI420Buffer
import livekit.org.webrtc.PeerConnectionFactory
import livekit.org.webrtc.VideoFrame
import livekit.org.webrtc.VideoSink
import livekit.org.webrtc.VideoSource
import livekit.org.webrtc.VideoTrack
import java.util.concurrent.atomic.AtomicInteger

/**
 * Debug-only harness that proves the production [CallVideo] composable can
 * render a live WebRTC VideoTrack without a camera, an SFU, or networking.
 *
 * A fixed bright-green I420 frame is pushed into a VideoSource at 30 fps from
 * a HandlerThread. The same CallVideo/TextureView/EglRenderer path used by the
 * real call screen consumes it.
 */
class SyntheticVideoActivity : ComponentActivity() {
    private var eglBase: EglBase? = null
    private var factory: PeerConnectionFactory? = null
    private var source: VideoSource? = null
    private var track: VideoTrack? = null
    private var frameThread: HandlerThread? = null
    private var frameHandler: Handler? = null

    @Volatile
    private var pumping = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Matches CallManager.ensurePeerFactoryInitialized(): native WebRTC
        // initialization happens on the main thread before any factory use.
        PeerConnectionFactory.initialize(
            PeerConnectionFactory.InitializationOptions.builder(this)
                .setEnableInternalTracer(false)
                .createInitializationOptions(),
        )
        val egl = EglBase.create()
        eglBase = egl
        android.util.Log.i(
            "SyntheticVideo",
            "EglBase ready ctx=${System.identityHashCode(egl.eglBaseContext)}",
        )
        runCatching {
            EglThread.create(null, egl.eglBaseContext, null).also { probe ->
                android.util.Log.i("SyntheticVideo", "probe EglThread created")
                probe.release()
            }
        }.onFailure {
            android.util.Log.e("SyntheticVideo", "probe EglThread create FAILED", it)
        }
        val created = PeerConnectionFactory.builder()
            .setVideoEncoderFactory(DefaultVideoEncoderFactory(egl.eglBaseContext, true, true))
            .setVideoDecoderFactory(DefaultVideoDecoderFactory(egl.eglBaseContext))
            .createPeerConnectionFactory()
        factory = created

        val videoSource = created.createVideoSource(false)
        source = videoSource
        videoSource.adaptOutputFormat(WIDTH, HEIGHT, FPS)
        val videoTrack = created.createVideoTrack(TRACK_ID, videoSource)
        track = videoTrack
        videoTrack.setEnabled(true)
        val received = AtomicInteger()
        videoTrack.addSink(
            VideoSink { frame ->
                val count = received.incrementAndGet()
                if (count == 1 || count % 30 == 0) {
                    android.util.Log.i(
                        "SyntheticVideo",
                        "track sink frames=$count ${frame.rotatedWidth}x${frame.rotatedHeight}",
                    )
                }
            },
        )

        startFramePump(videoSource)

        setContent {
            VeilTheme {
                Box(Modifier.fillMaxSize().background(Color.Black)) {
                    CallVideo(
                        track = videoTrack,
                        eglContext = egl.eglBaseContext,
                        revision = 0,
                        modifier = Modifier.fillMaxSize(),
                    )
                }
            }
        }
    }

    private fun startFramePump(videoSource: VideoSource) {
        val thread = HandlerThread("synthetic-video-frames").apply { start() }
        frameThread = thread
        val handler = Handler(thread.looper)
        frameHandler = handler
        pumping = true

        val frameBuffer = greenBuffer()
        val observer = videoSource.capturerObserver
        observer.onCapturerStarted(true)
        handler.post(
            object : Runnable {
                override fun run() {
                    if (!pumping) return
                    runCatching {
                        observer.onFrameCaptured(
                            VideoFrame(frameBuffer, 0, System.nanoTime()),
                        )
                    }.onFailure {
                        android.util.Log.e("SyntheticVideo", "Could not submit frame", it)
                    }
                    handler.postDelayed(this, FRAME_INTERVAL_MS)
                }
            },
        )
    }

    private fun greenBuffer(): JavaI420Buffer {
        val buffer = JavaI420Buffer.allocate(WIDTH, HEIGHT)
        val y = 145.toByte()
        val u = 54.toByte()
        val v = 34.toByte()
        val planeY = buffer.dataY
        while (planeY.hasRemaining()) planeY.put(y)
        val planeU = buffer.dataU
        while (planeU.hasRemaining()) planeU.put(u)
        val planeV = buffer.dataV
        while (planeV.hasRemaining()) planeV.put(v)
        return buffer
    }

    override fun onDestroy() {
        pumping = false
        runCatching { frameHandler?.removeCallbacksAndMessages(null) }
        runCatching { frameThread?.quitSafely() }
        runCatching { source?.capturerObserver?.onCapturerStopped() }
        frameHandler = null
        frameThread = null
        // The WebRTC factory, EGL context, source, and track are intentionally
        // left alive until the debug process exits. The CallVideo composition
        // disposes after onDestroy (lifecycle DESTROYED), and tearing the
        // native track/source down first would let that removal touch freed
        // native objects. This harness is only installed by debug builds.
        super.onDestroy()
    }

    private companion object {
        const val TRACK_ID = "synthetic-video"
        const val WIDTH = 640
        const val HEIGHT = 360
        const val FPS = 30
        const val FRAME_INTERVAL_MS = 1000L / FPS
    }
}
