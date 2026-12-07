# Veil operations

## Topology

| Piece | Where | Notes |
| --- | --- | --- |
| API (`api.peeky.cc`) | Oracle (primary) | Named Cloudflare Tunnel; two local workers behind the edge router |
| Telegram media gateway | Oracle | Port 8787 |
| Edge router | Oracle | Port 8790: `/v1/*`, `/healthz`, `/readyz`, `/downloads/*` single active worker 8082 (8080/8081/8083 have conflicting local services); everything else → gateway 8787 |
| Postgres / Valkey | remote managed | shared by both API hosts |
| Media | Telegram only | no media, cache or backups on Oracle disk |
| Downloads site / release files | Cloudflare Workers (`veil-site`, `veil-media`) | `veil.peeky.cc`, `dl.peeky.cc` (same worker, `/downloads/*` proxied to the API), `media.peeky.cc` |
| Social link resolver | Oracle (cobalt) | resolver/streamer only, no storage |

## Android builds

`.github/workflows/release-android.yml` builds the APK on `ubuntu-latest` (Rust
core with NDK 27 + Gradle). The Oracle host is ARM64 and cannot run Google's
x86_64 NDK, and instabox is no longer used.

Release builds are `arm64-v8a` only, R8-minified and resource-shrunk, which is
why the published APK is ~19.5 MB instead of the ~86 MB four-ABI debug build.
The debug APK is still attached to the workflow run for testing.

Signing uses one stable key stored in the `Penj837nl/veil` repository secrets
(`VEIL_KEYSTORE_BASE64`, `VEIL_KEYSTORE_PASSWORD`, `VEIL_KEY_ALIAS`,
`VEIL_KEY_PASSWORD`). Keep a copy of that keystore somewhere safe: losing it
means future APKs can no longer install as updates over earlier ones. The
working copy on this host is `.keys/veil-release.jks` (git-ignored).

## Client media preparation

Photos are downscaled to 1600 px on the longest side and re-encoded at quality
82 before upload: Android and Windows produce JPEG (PNG when the source has
transparency), Apple uses ImageIO so HEIC picked on iOS is handled natively.
GIFs keep every frame, images already under 400 KB and 1600 px are sent
untouched, and any decode failure falls back to the original bytes. Voice notes
record AAC-LC mono at 24 kHz / 32 kbps (~60 KB per 15 s). Video and documents
are never re-encoded on the device.

Typical result: a 4 MB camera photo uploads as ~150–250 KB and a one-minute
voice note as ~240 KB, which cuts Telegram-bound egress (the Oracle side of the
always-free allowance) by roughly an order of magnitude.

Android posts media through a single **synchronous** `message.uploadMany` call:
the Rust core uploads every file and sends the message in the same request, so
the Kotlin layer inserts the real server message (or shows a concrete error).
The old per-file event flow could leave uploads orphaned and the bubble stuck
as client-only. Voice notes use the same synchronous `message.upload` path with
a real filename and `audio/mp4` mime.

Notifications are configured under Settings on Android and iOS (messages,
calls, sound). They are local notifications posted by the app when a message or
call arrives for another conversation; there is no APNs/FCM push service.

Because `dl.peeky.cc` is a Worker custom domain, its `/downloads/*` proxy
fetches the API URL **without the `?b=` build token**, so a new binary must
still be purged at the base URL (`https://dl.peeky.cc/downloads/<file>` and the
`api.peeky.cc` equivalent). The token only busts the browser cache; skipping
the base purge silently serves the previous build.

Links open immediately in an in-app browser (Chrome Custom Tabs on Android,
SFSafariViewController/WKWebView on Apple) — there is no "Open link" button or
confirmation dialog. iOS starts each conversation at the newest message and
shows a jump-to-latest button once the reader scrolls up.

Photos are prefetched for the newest ~40 messages (and videos' poster frames
for the whole chat) as soon as a conversation opens, so scrolling into them
does not start a download. Avatars are served from the stable
`/v1/avatars/<user>?v=<attachment>` route, proxied by the API and cached at the
Cloudflare edge for an hour; this is why they paint from cache on later opens
instead of refetching a daily-changing signed URL.

## Hosting

Oracle is the only host: `api.peeky.cc` (named Cloudflare Tunnel) → edge router
8790 → API worker 8082, Telegram gateway on 8787. Instabox and the old
heartbeat/failover pair are retired.

`x-veil-node` on every response tells you which worker answered:

```
curl -sD - -o /dev/null https://api.peeky.cc/healthz | grep x-veil-node
```

## Services

Oracle (systemd): `veil-api@8082`, `veil-telegram`,
`veil-edge-router`, `veil-edge-tunnel`. The repo lives in `/home/opc/Veil`;
the runtime copy is `/opt/veil-api` (systemd cannot read env files under
`/home` with SELinux enforcing). Only worker 8082 is enabled; ports 8080 and
8081 are occupied by unrelated local services, so the edge router and the SFU
callback must both target 8082.

The API runs the esbuild bundle (`dist/index.js`), not `tsx`: ~110 MB RSS and
~1 s startup. `systemctl --user restart veil-api` rebuilds it first.

## Deploying

1. `npm run typecheck && npm test`
2. `npm --workspace @veil/api run build`
3. `npm --workspace @veil/api run build`
4. Deploy to `/opt/veil-api` (copy `apps/api/dist` and restart the workers):
   ```
   sudo cp apps/api/dist/index.js /opt/veil-api/apps/api/dist/index.js
   sudo rm -rf /opt/veil-api/apps/api/dist/migrations
   sudo cp -r apps/api/dist/migrations /opt/veil-api/apps/api/dist/
   sudo systemctl restart veil-api@8082
   ```
5. Apps: bump versions, run the release workflows, publish hashes.

## Media edge (Cloudflare)

`api.peeky.cc/m/*` (and legacy `media.peeky.cc/m/*`) are cached at the edge for a
year with immutable headers, `Access-Control-Allow-Origin: *`, `Accept-Ranges:
bytes` and no `Set-Cookie` (required for Cloudflare to cache). A Cache Rule (`http_request_cache_settings`) makes
this explicit; the first fetch is a `MISS`, every later fetch and every range
request is a `HIT`, so repeat views and scrubbing cost zero Oracle egress and
never touch the gateway.

```
curl -sD - -o /dev/null <signed media url> | grep -i cf-cache   # MISS then HIT
curl -sD - -o /dev/null -H 'Range: bytes=0-99' <url>            # 206 HIT
```

Verified on a 12 MB object: `bytes=0-1048575` is `MISS` then `HIT`; a second,
non-overlapping range is served `HIT` as well, and a full fetch is stitched
from the cached ranges. So scrubbing and re-watching never wake the origin
again.

Smart Tiered Cache is not exposed by the API on this zone; enable it once in
Cloudflare → Caching → Tiered Cache if the dashboard offers it.

## SFU callback

`/etc/veil-sfu.env` must point `SFU_API_CALLBACK_URL` at the local API worker:

```
SFU_API_CALLBACK_URL=http://127.0.0.1:8082/internal/sfu/event
```

The `/internal/sfu/event` route is intentionally not exposed through the edge
router or `api.peeky.cc`. Pointing this at a public/retired tunnel host makes
every SFU `joined`/SDP/ICE callback fail and calls never connect.

## TURN

Three tiers, returned by `GET /v1/calls/ice`:

1. `stun:stun.cloudflare.com:3478` (+ Google as backup) — direct P2P.
2. `turn:openrelay.metered.ca:443?transport=tcp` — free Metered relay.
3. `turn:turn.peeky.cc:3478?transport=udp` — Oracle coturn with **time-limited
   HMAC credentials** (`<expiry>:veil`, HMAC-SHA1 over the username, TTL 1h),
   `max-bps=600000`, relays 49152–65535, no logs, no disk.

The VCN security list now allows `3478/udp`, `3478/tcp`, `5349/tcp` and
`49152–65535/udp` (source port `All`). Verified from three external nodes and
with real allocations over both UDP and TCP through the public IP.

## Egress guard

`veil-bw-guard.timer` runs every 5 minutes and keeps Oracle inside the always-free
allowance: state lives in `/dev/shm`, and at 9.5 TB of monthly egress it stops
coturn and drops the relay range.

## Storage rules

- No user data on Oracle disk: media spool is `/dev/shm/veil-media` (tmpfs).
- No backups on Oracle; user media lives in Telegram.
- Release artifacts (APK/IPA/DMG/EXE) sit in `/opt/veil-api/apps/api/data/media/downloads`
  (public files, not user data) and are served with immutable caching.
- Logs are journald-only.
