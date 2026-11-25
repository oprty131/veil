# Calls

> **Status:** the signaling API and token service are implemented and tested. Android, iOS, and macOS include native call buttons, incoming-call UI, LiveKit media stages, microphone/camera capture, and screen sharing (iOS needs a Broadcast Upload Extension). Windows still ships messaging only. Native clients require LiveKit; they intentionally reject the `mesh` provider.

Veil supports two call providers:

| Provider | When | Group calls | Screen share |
| --- | --- | --- | --- |
| `livekit` | `LIVEKIT_URL`, `LIVEKIT_API_KEY`, `LIVEKIT_API_SECRET` set | yes | Android, macOS, iOS with extension |
| `mesh` | LiveKit not configured | no (1:1) | no |

The server chooses the provider when the call is created and exposes it in `CallDto.provider`. A native client should render a LiveKit or mesh stage based on that value.

## REST lifecycle

```text
POST   /v1/calls                    { conversationId, mode: "audio" | "video" }
POST   /v1/calls/:id/accept         callee joins
POST   /v1/calls/:id/reject         callee declines
POST   /v1/calls/:id/leave          participant leaves
POST   /v1/calls/:id/end            initiator ends for everyone
GET    /v1/calls/:id
POST   /v1/calls/:id/token          LiveKit join token (provider=livekit)
GET    /v1/calls/ice                ICE servers + livekit flag
```

Creating a call rings every other member over the WebSocket (`call.ring`). Status changes fan out as `call.state` with the full call object. Participants have `invited / joined / left / declined` states.

## LiveKit flow

1. `POST /v1/calls` with LiveKit configured creates a room and returns provider `livekit`.
2. The callee accepts; the caller receives `call.state` with status `active`.
3. Both clients call `POST /v1/calls/:id/token`, which returns `{ token, url, roomName, iceServers, provider }`. Tokens are scoped to the call room and the authenticated user.
4. The native app connects with the LiveKit Swift SDK on Apple or the LiveKit Android SDK on Android, publishes microphone (and camera for video), and renders subscribed video tracks in the native call stage.

LiveKit handles SFU routing, group calls, reconnection and screen sharing. It needs UDP reachability; in production run it behind a public IP with `7880/tcp` (signaling) and `7881/tcp`, `7882/udp` (media).

The Instabox sandbox only proxies HTTP/WebSocket traffic, so it cannot expose LiveKit media ports. A self-hosted LiveKit process inside Instabox will ring, but audio/video cannot connect. Use LiveKit Cloud or a host with a public IP (and TURN for restrictive networks) for working calls.

### Local LiveKit for development

```bash
docker compose up -d livekit
```

Then set:

```text
LIVEKIT_URL=ws://localhost:7880
LIVEKIT_API_KEY=devkey
LIVEKIT_API_SECRET=secret
```

The compose file runs LiveKit in dev mode with those keys. From a physical device use your machine's LAN IP instead of localhost.

## Mesh flow

Mesh is a direct `RTCPeerConnection` between two clients, signaled through the chat WebSocket. The server never sees media. The native apps do not implement mesh; they require LiveKit so that every call has the same native stage, reconnection, and screen-share behavior.

1. `POST /v1/calls` (provider `mesh`) rings the callee.
2. Callee accepts; both mount `MeshStage`, which opens microphone/camera and creates a peer connection with the ICE servers from `GET /v1/calls/ice`.
3. The caller sends `{ t: "call.signal", callId, to, data: { kind: "offer", sdp } }`; the callee answers with `answer` and both trickle `ice` candidates.
4. Signals arriving before the stage mounts are buffered in the call store and replayed on handler registration.
5. Hangup sends `{ kind: "bye" }` and stops local tracks.

Mesh needs a TURN server in restrictive networks:

```text
STUN_URLS=stun:stun.l.google.com:19302
TURN_URL=turn:turn.example.com:3478
TURN_USERNAME=...
TURN_CREDENTIAL=...
```

Without TURN, calls fail on symmetric NATs and some mobile networks.

## Native client requirements

- **Apple**: uses the LiveKit Swift SDK pinned to `2.10.0`. The app requests microphone/camera authorization before joining and declares the audio-input/camera entitlements. macOS screen sharing uses the system screen-recording permission. iOS screen sharing needs a Broadcast Upload Extension and an app group, which are not included.
- **Android**: uses `io.livekit:livekit-android:2.29.2`, declares `RECORD_AUDIO`, `CAMERA`, and `FOREGROUND_SERVICE_MEDIA_PROJECTION`, and requests runtime microphone/camera permissions before joining. Screen sharing uses the system MediaProjection consent dialog.
- **Windows**: the WPF app has no media stack yet; a Windows-capable LiveKit client is still to be chosen.
- Native calls require the server to report `provider == "livekit"`; the `mesh` provider remains available to browser clients and API tests.

## Tests

The integration suite exercises the mesh path end to end: call creation, ring frame, accept, `call.signal` forwarding in both directions, leave, and provider/room assertions. LiveKit joins are not part of the suite because they require an SFU. The token service checks that the call exists, that the caller is a participant, and that the call has a room before signing a token.
