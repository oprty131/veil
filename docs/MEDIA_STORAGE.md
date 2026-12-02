# Media storage and delivery

Veil stores live attachments as Telegram documents in the private `Vault` channel and delivers them through a small Telegram gateway plus a Cloudflare Worker. The API host runs the gateway locally for normal uploads and reads; Oracle remains a fallback. Neither gateway keeps a media cache: each only stages an upload in `/tmp` long enough to hand it to Telegram, then deletes it.

## Why this shape

- Uploads up to 49 MiB use Telegram's Bot API `sendDocument` fast path. Larger files use Telethon MTProto `send_file`, which supports up to 2 GB. The Bot API's 50 MB request limit is why 49 MiB is the threshold.
- The API normally sends uploads to a gateway on `127.0.0.1:8789`. That keeps the bytes on the API host instead of crossing the slow API-host-to-Oracle link, and measured 10 MB API uploads dropped to a few seconds. If the local gateway is unavailable, the API retries the Oracle gateway.
- Uploads never pass through a Cloudflare Worker. Cloudflare's cache holds objects up to 512 MB; the Worker caches every media type up to that limit, including videos, voice notes and documents.
- The first view warms the full object into Cloudflare's edge cache; later plays, seeks and viewers in the same colo are served without touching the VPS.

## Components

```mermaid
flowchart LR
  C[Client] -->|POST /v1/media| API[Fastify API]
  API -->|POST /internal/upload| LGW[Local gateway :8789]
  API -.->|fallback| OGW[Oracle gateway]
  LGW -->|Bot API / send_file| TG[(Private Telegram channel)]
  OGW -->|Bot API / send_file| TG
  API -->|signed URL| C
  C -->|GET/HEAD/Range| CF[Cloudflare Worker]
  CF -->|cache <=512 MB| EDGE[(Cloudflare edge)]
  CF -->|GET/HEAD/Range| OGW
  C -->|range miss| CF
```

### API

`apps/api/src/services/telegramGateway.ts` uploads the multipart body to `TELEGRAM_GATEWAY_URL` with `x-veil-origin-secret`, then retries `TELEGRAM_GATEWAY_FALLBACK_URL` if the first endpoint fails. `storeUpload` writes `storage = 'telegram'` and `storage_key = 'tg:<bot_id>:<message_id>'`. The local temp file is unlinked after the upload, whether it succeeds or fails. `mediaDelivery` redirects `GET /v1/media/:id` to a signed URL; it never proxies the bytes.

The API host also runs a persistent read-through media cache in the native core at `MEDIA_CACHE_BYTES` (512 MB). It keeps recently viewed images and files across launches and evicts the oldest entries when it grows past the cap. Videos are streamed from their signed URL by the native player, so they do not fill this cache.

### Telegram gateways (local and Oracle)

`apps/telegram-gateway/gateway.py` runs on the API host at `127.0.0.1:8789` (`scripts/telegram-gateway-local.sh`) and on Oracle as `veil-telegram.service` behind nginx on `media-origin.peeky.cc`. Both use the same bot sessions and channel. A gateway:

- loads bot tokens and the channel id from its environment file;
- persists one MTProto session per token (local `.runtime/veil-telegram/sessions`, Oracle `/var/lib/veil-telegram`);
- accepts a 2 GB upload only with `x-veil-origin-secret`;
- chooses the least-busy bot, then uses Bot API `sendDocument` for files up to 49 MiB and Telethon `send_file(..., force_document=True)` above that;
- serves `GET`/`HEAD` `/m/<attachment-id>` after validating the signed URL;
- streams ranges with `iter_download(..., offset=start, file_size=size)`;
- keeps no on-disk copy after the upload completes.

Bot selection is independent per upload. A message can only be read by the bot that sent it, which is why the storage key records the bot id.

### Cloudflare Worker

`cloudflare/media-worker` validates the HMAC and serves both Telegram-gateway and legacy B2 objects. Range requests are proxied immediately and the full object is warmed into the edge cache in the background. The cache key is based on the attachment id and storage key, not the changing signature, so a reload hits the same object. All signed media URLs use `media.peeky.cc`; `MEDIA_CACHE_MAX_BYTES` defaults to 512 MB.

## Environment

API:

```text
MEDIA_PUBLIC_BASE=https://media.peeky.cc
MEDIA_STREAM_BASE=https://stream.peeky.cc
MEDIA_SIGNING_SECRET=<same secret as the gateway>
MEDIA_URL_TTL_SEC=86400
TELEGRAM_GATEWAY_URL=http://127.0.0.1:8789
TELEGRAM_GATEWAY_FALLBACK_URL=https://media-origin.peeky.cc
TELEGRAM_GATEWAY_UPLOAD_URL=
TELEGRAM_GATEWAY_SECRET=<same value as TELEGRAM_ORIGIN_SECRET>
MAX_UPLOAD_BYTES=2147483648
```

Gateway `/etc/veil/telegram.env` (mode 640, group `veil`):

```text
TELEGRAM_API_ID=...
TELEGRAM_API_HASH=...
TELEGRAM_BOT_TOKENS=<comma-separated bot tokens>
TELEGRAM_CHANNEL_ID=<private channel id>
MEDIA_SIGNING_SECRET=...
TELEGRAM_ORIGIN_SECRET=...
```

Worker secrets: `MEDIA_SIGNING_SECRET`, `ORIGIN_SECRET`. Worker vars: `ORIGIN_BASE=https://api.peeky.cc` (the API host).

## Deployment

1. Create the private channel, add every bot as an administrator with posting rights, and put the bot tokens in `TELEGRAM_BOT_TOKENS`.
2. Install the gateway files under `/opt/veil-telegram`, create the venv, and enable `veil-telegram.service` as the fallback/read origin. On the API host, create `.runtime/veil-telegram/telegram.env` (mode 600) and start `scripts/telegram-gateway-local.sh`; install its `setsid` command as a local service if the host restarts often.
3. Install `apps/telegram-gateway/nginx-media.conf`, issue a certificate for `media-origin.peeky.cc` and `stream.peeky.cc`, and reload nginx. `media-origin` must be DNS-only; `stream` and `media` are proxied.
4. Deploy the Worker (`wrangler deploy`) with its route on `media.peeky.cc/*` and set both secrets.
5. Set the API variables above and restart the API. Keep `TELEGRAM_GATEWAY_UPLOAD_URL` empty (or point it at a DNS-only gateway): routing uploads through `api.peeky.cc` puts them behind Cloudflare's request-body limit and multi-minute videos fail. `GET /health` on both gateways must list every configured bot. If the shell exports an old `TELEGRAM_GATEWAY_URL`, pass the local URL explicitly when starting the API, because a non-empty inherited variable wins over `.env`.

Certificate renewal is handled by `certbot renew` from `/etc/cron.d/veil-certbot`; the deploy hook reloads nginx.

## Limits and failure modes

- MTProto bot upload limit is 2 GB; the gateway, nginx (`client_max_body_size 2g`), and API all enforce the same ceiling.
- A bot cannot read another bot's channel message. If a bot is removed or its token is revoked, all media whose key names that bot becomes unreadable; replicate or re-upload those files.
- Telegram may return `FloodWait` when a new bot session is first authorized. Sessions are persisted, so a normal restart reuses them; do not restart repeatedly while waiting.
- Cloudflare cache objects are capped at 512 MB. The Worker caches complete images, voice notes, documents and videos up to `MEDIA_CACHE_MAX_BYTES`; the first range view warms the full object in the background.
- A signed URL is the authorization for reads. Treat it as a bearer secret; expiry is checked before a cache hit. All media URLs use `media.peeky.cc`; the Worker proxies a cold range once, then serves later ranges from Cloudflare's cache.
- Upload speed above 49 MiB is MTProto-bound; the local gateway avoids the API-host-to-Oracle transfer but cannot make Telegram upload a large file faster than its connection allows.
- The gateway is not end-to-end encrypted. Telegram and anyone with the bot tokens/channel access can read the plaintext media.

## Legacy B2 rows

Rows with `storage = 'b2'` predate the gateway. They are only readable through the legacy B2 fallback and are unavailable while the B2 download cap is exceeded. `npm --workspace @veil/api run media:migrate:telegram` moves rows that still have a local file, and now also downloads B2 objects to a temporary file, uploads them, updates the row, and deletes the B2 object only after the update. It is safe to run repeatedly. If the B2 cap resets, run it again (or schedule it) to recover the remaining rows without re-uploading them by hand.