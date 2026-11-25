package app.veil.mobile.data

import android.content.Context
import android.content.Intent
import io.livekit.android.LiveKit
import io.livekit.android.events.RoomEvent
import io.livekit.android.events.collect
import io.livekit.android.room.Room
import io.livekit.android.room.track.LocalVideoTrack
import io.livekit.android.room.track.screencapture.ScreenCaptureParams
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch

/** Thin wrapper around the LiveKit room. All UI state stays in AppModel. */
class CallManager(
    private val context: Context,
    private val scope: CoroutineScope,
    private val onStatus: (String, String?) -> Unit,
    private val onTracksChanged: () -> Unit,
) {
    var room: Room? = null
        private set
    private var eventsJob: Job? = null

    suspend fun connect(url: String, token: String, video: Boolean) {
        disconnect()
        val next = LiveKit.create(context)
        room = next
        eventsJob = scope.launch {
            next.events.collect { event ->
                when (event) {
                    is RoomEvent.Connected -> onStatus("connected", null)
                    is RoomEvent.Reconnecting -> onStatus("reconnecting", null)
                    is RoomEvent.Reconnected -> onStatus("connected", null)
                    is RoomEvent.Disconnected -> {
                        onStatus("disconnected", event.error?.message)
                        onTracksChanged()
                    }
                    is RoomEvent.TrackSubscribed,
                    is RoomEvent.TrackUnsubscribed,
                    is RoomEvent.TrackPublished,
                    is RoomEvent.TrackUnpublished,
                    is RoomEvent.TrackMuted,
                    is RoomEvent.TrackUnmuted,
                    is RoomEvent.ParticipantConnected,
                    is RoomEvent.ParticipantDisconnected,
                    -> onTracksChanged()
                    else -> Unit
                }
            }
        }
        onStatus("connecting", null)
        next.connect(url, token)
        next.localParticipant.setMicrophoneEnabled(true)
        if (video) {
            runCatching { next.localParticipant.setCameraEnabled(true) }
        }
        onTracksChanged()
    }

    suspend fun setMicrophone(enabled: Boolean) {
        room?.localParticipant?.setMicrophoneEnabled(enabled)
    }

    suspend fun setCamera(enabled: Boolean) {
        room?.localParticipant?.setCameraEnabled(enabled)
    }

    fun switchCamera() {
        val publication = room?.localParticipant?.getTrackPublication(io.livekit.android.room.track.Track.Source.CAMERA)
        (publication?.track as? LocalVideoTrack)?.switchCamera()
    }

    suspend fun setScreenShare(enabled: Boolean, permissionData: Intent? = null): Boolean {
        val current = room ?: return false
        return if (enabled) {
            val data = permissionData ?: return false
            current.localParticipant.setScreenShareEnabled(true, ScreenCaptureParams(data))
        } else {
            current.localParticipant.setScreenShareEnabled(false)
        }
    }

    fun disconnect() {
        eventsJob?.cancel()
        eventsJob = null
        val current = room
        room = null
        if (current != null) {
            scope.launch { runCatching { current.disconnect() } }
        }
    }
}
