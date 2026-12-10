# Calls

Veil calls use a small **Pion SFU** on Oracle for media. There is no LiveKit
server, no LiveKit SDK, and no WebSocket listener on Oracle.

The split is deliberate:

- **Instabox** hosts the API, the only public WebSocket, PostgreSQL/Valkey
  clients, and call lifecycle signaling.
- **Oracle** hosts the Pion SFU, a TURN/TLS fallback, and the Telegram media
  gateway. It never accepts a public WebSocket; the media gateway serves only
  HTTP uploads and signed reads.
- **Telegram** stores media, and Cloudflare caches image/audio/small-video reads. Postgres
  and Valkey remain third-party.

Because the Instabox sandbox proxies HTTP and WebSocket only, raw WebRTC media
cannot terminate there. Oracle is the smallest possible media component, not a
second application host.

## Providers

| Provider | When | Native clients |
| --- | --- | --- |
| `sfu` | `SFU_URL` configured | Android, iOS, macOS, Windows |
| `mesh` | no SFU configured | browser/API fallback only |

New calls choose `sfu` when the SFU is configured. Native clients require
`provider == "sfu"` and show a clear error rather than pretending to connect.

## Signaling path

```text
client A ──WebSocket──▶ Instabox API ──HTTPS POST /signal──▶ Pion SFU
client B ◀─WebSocket─── Instabox API ◀─HTTPS /internal/sfu/event── Pion SFU
```

The SFU is request/response only. Instabox forwards each client signal with the
shared SFU secret; the SFU posts SDP/ICE back to Instabox's internal callback
route, which fans it out over the existing chat socket.

The client sends:

```json
{ "t": "call.signal", "callId": "...", "to": "sfu", "data": { "type": "join" } }
```

Supported signal types are `join`, `leave`, `offer`, `answer`, and
`candidate`. Offers are accepted only on the publisher connection; the SFU
creates the subscriber offer. Candidate objects are queued until the remote
description exists.

## REST lifecycle

```text
POST   /v1/calls                    { conversationId, mode: "audio" | "video" }
POST   /v1/calls/:id/accept         callee joins
POST   /v1/calls/:id/rejoin         reconnect restores a joined participant
POST   /v1/calls/:id/reject         callee declines
POST   /v1/calls/:id/leave          participant leaves
POST   /v1/calls/:id/end            initiator ends for everyone
GET    /v1/calls/:id
GET    /v1/calls/presence           which DM peers are currently in a call
POST   /v1/calls/:id/token          SFU ICE servers for this participant
GET    /v1/calls/ice                ICE servers + sfu flag
```

`POST /v1/calls/:id/token` requires an active or ringing SFU call and returns:

```json
{
  "provider": "sfu",
  "url": "https://sfu.peeky.cc",
  "iceServers": [
    { "urls": ["stun:stun.l.google.com:19302"] },
    {
      "urls": ["turns:turn.peeky.cc:443?transport=tcp"],
      "username": "veil",
      "credential": "..."
    }
  ]
}
```

The token response intentionally has no LiveKit token, room name, or join
secret. ICE credentials are scoped to the authenticated participant by the API
but are static at the TURN server; rotate `TURN_CREDENTIAL` and the coturn
config together.

STUN entries have no username or credential. Native clients must not pass empty
or null values into an ICE-server constructor: Android's three-argument
`PeerConnection.IceServer(url, username, credential)` threw
`username == null` and broke calls. Build each entry with
`IceServer.builder(url)` and set username/password only when they are non-blank.

## Media and NAT

The SFU advertises its Oracle public address and a UDP relay range. Ideal path:

```text
client ──UDP 50000-60000──▶ Oracle SFU
```

The OCI security list in this deployment does **not** allow that UDP range and
there are no OCI API credentials available to change it. The supported fallback
is TURN over TLS on TCP 443:

```text
client ──TLS 443──▶ HAProxy (SNI turn.*) ──▶ coturn ──UDP──▶ Oracle SFU
```

HAProxy routes by TLS SNI. `turn.peeky.cc` goes to coturn on
`127.0.0.1:5349`; every other host goes to nginx on `127.0.0.1:4443`.
Coturn relays from `61000-62000` and allows the SFU's private and public
addresses as peers. It deliberately advertises the **private** relay address
(`10.0.1.168`) in TURN allocations because the only peer that ever uses a relay
candidate is the SFU on the same host. Advertising `79.76.99.240` makes the SFU
send to Oracle's public IP, which the VCN does not hairpin back to the local
relay socket. The TURN control connection still arrives on public TCP 443.

If the OCI UDP ingress range is opened later, direct UDP becomes the preferred
path automatically; TURN remains the fallback for restrictive networks.

## Configuration

API (`.env`):

```text
SFU_URL=https://sfu.peeky.cc/signal
SFU_SHARED_SECRET=...
SFU_CALLBACK_SECRET=...
SFU_PUBLIC_URL=https://sfu.peeky.cc

STUN_URLS=stun:stun.l.google.com:19302
TURN_URL=turns:turn.peeky.cc:443?transport=tcp
TURN_USERNAME=veil
TURN_CREDENTIAL=...
```

Oracle `/etc/veil-sfu.env`:

```text
SFU_LISTEN=127.0.0.1:7880
SFU_PUBLIC_IP=79.76.99.240
SFU_API_CALLBACK_URL=http://127.0.0.1:8082/internal/sfu/event
SFU_API_SECRET=<same as SFU_CALLBACK_SECRET>
SFU_SHARED_SECRET=<same as SFU_SHARED_SECRET>
SFU_UDP_PORT_MIN=50000
SFU_UDP_PORT_MAX=60000
```

The SFU listens on loopback only. Nginx exposes it at
`https://sfu.peeky.cc/signal` with TLS; HAProxy sends that SNI to
nginx. Never expose `7880` publicly.

The combined call certificate lives under
`/etc/letsencrypt/live/veil-calls/` and covers `sfu.peeky.cc`, `turn.peeky.cc`,
and the old `sslip.io` names. It is copied to
`/etc/coturn/{fullchain,privkey}.pem`. The certbot deploy hook at
`/etc/letsencrypt/renewal-hooks/deploy/veil-turn.sh` refreshes them and
restarts coturn.

## Native stacks

- **Android**: raw Google WebRTC via `io.github.webrtc-sdk:android-prefixed`.
  The Java package is `livekit.org.webrtc.*` because that is how the binary
  artifact is namespaced; it is not the LiveKit SDK or service.
- **Apple**: raw Google WebRTC via the `LiveKitWebRTC` XCFramework. The
  framework binary is a WebRTC build, not a LiveKit server/SDK integration.
- **Windows**: WebView2/Chromium WebRTC, bridged to the native Rust realtime
  socket. No browser WebSocket to Oracle.
- **Rust core**: owns the Instabox WebSocket and emits/consumes `call.signal`
  frames.

All native clients build ICE configuration from
`POST /v1/calls/:id/token`, not a hardcoded STUN server. The publisher and
subscriber peer connections both receive the TURN credentials.

## Tests

```bash
npm test                       # API lifecycle/signaling; no real media
npm run typecheck
```

TURN allocation was verified from outside Oracle over
`turns:turn.peeky.cc:443?transport=tcp`; bidirectional relay was verified on
this TURN path before the hostname switch. A real device call still needs to be
run against the deployed apps; there is no Android emulator or Apple host in
this build environment.

## Known limitations

- Screen sharing is not finished on Android, iOS, macOS, or Windows.
- iOS screen sharing additionally requires a Broadcast Upload Extension and app
  group, which are not included.
- OCI UDP ingress remains closed; TURN/TLS is the working fallback. Opening UDP
  is an infrastructure change outside this repository.
