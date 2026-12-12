# Veil capacity and free-tier limits

This is the measured status after the December 2026 call/media fixes. Release
1.12 adds direct P2P for 1:1 calls (Android 3.2.36 / Apple 3.3.22); the SFU is
now the fallback for group calls and older clients, not the primary 1:1 path.

## What is actually stored where

| Data | Location | Current size |
|---|---|---:|
| Users, messages, conversations | PostgreSQL (`hostbrr`) | 14 MB |
| Chat images/video/audio | Telegram local Bot API (`tg:<bot>:<message>`) | ~986 MB, 648 attachments |
| Chat media fallback | Backblaze B2 | ~5 MB, 71 attachments |
| Local chat media | Oracle RAM/disk | 0 bytes |
| Release installers | Oracle disk, cached by Cloudflare | ~164 MB |
| Service code | Oracle disk | small |

Chat media is not on Oracle disk. The old 933 MB was release installers, not
user attachments.

## Chat-only capacity

The chat does not scale on media storage. It scales on PostgreSQL writes and
WebSocket fan-out.

- One Node API process on 4 cores: practical **10k–30k concurrent chat sockets**
  after descriptor/memory tuning.
- PostgreSQL at 1 GB: roughly **300k messages** at the current ~3.3 KB average
  with indexes; Telegram/B2 archiving means Postgres can keep only metadata and
  support millions of registered accounts.
- Practical single-node chat: **100k–500k monthly active users** with archiving
  and a 1 GB database; millions of registered/inactive users are possible.
- The current 14 MB database and 323 users are far below these limits.

## Call and screen-share capacity

Direct 1:1 calls now use WebRTC P2P. Oracle carries no call media unless the
call falls back to the SFU or is a group call. Oracle still gives 10 TB/month of
free egress for fallback/group media. Relay cost at the current capped bitrates:

| Media | Bitrate | Per hour | 10 TB/month |
|---|---:|---:|---:|
| Audio only | 50 kbps | 22.5 MB | ~444,000 h |
| Camera 720p | 1.5 Mbps | 675 MB | ~14,800 h |
| Screen share (default) | 1.2 Mbps | 540 MB | ~18,500 h |
| Camera + screen | 2.75 Mbps | 1.24 GB | ~8,000 h |

The SFU is capped at **3 CPUs / 2 GB** now (raised from 0.5 CPU / 256 MB), so
concurrency is no longer limited by the old memory cap. Practical relayed
concurrency is roughly **100–300 simultaneous 1:1 calls**, depending on tracks.

This means the current architecture supports roughly:

- **8k–18k screen-share hours/month** on Oracle's free egress.
- At 2 hours/month per active video user: **4k–9k monthly active video users**.
- At 1 hour/month: **8k–18k monthly active video users**.
- Chat-only usage can be 10–50× larger than the video-user count.

## Free TURN allowance

| Provider | Free/month | Card required |
|---|---:|---|
| Oracle egress | 10 TB | current account |
| ExpressTURN | 1 TB | no |
| Metered Open Relay | 20 GB | usually no |
| TurnWebrtc | 5 GB | no |
| Cloudflare STUN | unlimited | no |
| Cloudflare TURN | 1 TB | self-serve requires a card |

At 1.2 Mbps, 1 TB of TURN is only about **1,850 relayed hours**. At 600 kbps it
is about **3,700 hours**. That is why the target architecture assumes 85–95% of
calls connect directly P2P.

## What to change next for free scale

1. **P2P for 1:1 calls** — the only way to take call media off Oracle. The API
   already relays `call.signal` to a participant; clients need a P2P provider,
   ICE restart, and TURN fallback.
2. **Static-frame dropping** — detect unchanged screen frames and send one
   keepalive every 1.5 s. This is the largest win for text/UI sharing.
3. **Relay-aware bitrate** — 600–800 kbps for relayed screen share, 1.2–1.5
   Mbps camera, 15–24 fps.
4. **Ephemeral signaling** — close call WebSockets after ICE; use FCM/APNs to
   wake the callee. Keep chat sockets only while the app is active.
5. **Archive and prune** — move old messages/media to Telegram; keep Postgres
   metadata only.
6. **Horizontal signaling** — stateless API workers plus Redis/Valkey Pub/Sub
   when one Node process is no longer enough.

## Honest ceiling

With the current all-SFU path: **roughly 4k–9k monthly active video users** at
2 hours/month, while chat can serve **100k+ MAU**.

With P2P + free TURN at 600–800 kbps: **roughly 18k–45k monthly screen-share
hours/month**, or **10k–35k monthly active video users** at 1–2 hours/month,
depending on the direct-P2P ratio. Millions of registered chat accounts are
possible with archiving; millions of monthly active video users are not
possible on free egress alone.
