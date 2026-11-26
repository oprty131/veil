# Media storage and delivery

Veil stores live attachments as Telegram documents in the private `Vault` channel and delivers them through a small gateway on Oracle plus a Cloudflare Worker. The API does not keep a media cache on Oracle: the gateway only stages an upload in `/tmp` long enough to hand it to Telegram, then deletes it.

## Why this shape

- The Telegram Bot API only downloads files up to 20 MB. MTProto `upload.getFile` has a 2 GB limit, so the gateway uses Telethon and a bot session instead of the Bot HTTP API.
- Cloudflare's free cache can hold objects up to 512 MB, and Workers requests are capped at 100 MB on the free plan. Uploads therefore go directly to the DNS-only origin (`media-origin.peeky.cc`), never through a Worker.
- Images and audio are safe to cache at the edge. Video and large files use Telegram as the origin and support HTTP Range for seeking; ranges bypass the edge cache.

## Components

```mermaid
flowchart LR
  C[Client] -->|POST /v1/media| API[Fastify API]
  API -->|POST /internal/upload| GW[Telegram gateway / Oracle]
  GW -->|send_file| TG[(Private Telegram channel)]
  API -->|signed URL| C
  C -->|GET signed URL| CF[Cloudflare Worker]
  CF -->|cache image/audio| EDGE[(Cloudflare edge)]
  CF -->|GET/HEAD/Range| GW
  GW -->|iter_download| TG
```

### API

`apps/api/src/services/telegramGateway.ts` uploads the multipart body to the gateway with `x-veil-origin-secret`. `storeUpload` writes `storage = 'telegram'` and `storage_key = 'tg:<bot_id>:<message_id>'`. The local temp file is unlinked after the upload, whether it succeeds or fails. `mediaDelivery` redirects `GET /v1/media/:id` to a signed URL; it never proxies the bytes.

### Telegram gateway (Oracle)

`apps/telegram-gateway/gateway.py` runs as `veil-telegram.service` on `127.0.0.1:8787`, behind nginx on `media-origin.peeky.cc`. It:

- loads bot tokens and the channel id from `/etc/veil/telegram.env`;
- persists one MTProto session per token under `/var/lib/veil-telegram`;
- accepts a 2 GB upload only with `x-veil-origin-secret`;
- chooses the least-busy bot and calls `send_file(..., force_document=True)`;
- serves `GET`/`HEAD` `/m/<attachment-id>` after validating the signed URL;
- streams ranges with `iter_download(..., offset=start, file_size=size)`;
- keeps no on-disk copy after the upload completes.

Bot selection is independent per upload. A message can only be read by the bot that sent it, which is why the storage key records the bot id.

### Cloudflare Worker

`cloudflare/media-worker` validates the HMAC, forwards to the gateway, caches only full `GET` responses for Telegram-backed `image/*` and `audio/*` up to 25 MB, and passes Range requests through with `private, no-store`. The cache key is based on the attachment id and storage key, not the changing signature, so a reload hits the same object.

## Environment

API:

```text
MEDIA_PUBLIC_BASE=https://media.peeky.cc
MEDIA_STREAM_BASE=https://stream.peeky.cc
MEDIA_SIGNING_SECRET=<same secret as the gateway>
MEDIA_URL_TTL_SEC=86400
TELEGRAM_GATEWAY_URL=https://media-origin.peeky.cc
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

Worker secrets: `MEDIA_SIGNING_SECRET`, `ORIGIN_SECRET`. Worker vars: `ORIGIN_BASE=https://media-origin.peeky.cc`.

## Deployment

1. Create the private channel, add every bot as an administrator with posting rights, and put the bot tokens in `TELEGRAM_BOT_TOKENS`.
2. Install the gateway files under `/opt/veil-telegram`, create the venv, and enable `veil-telegram.service`.
3. Install `apps/telegram-gateway/nginx-media.conf`, issue a certificate for `media-origin.peeky.cc` and `stream.peeky.cc`, and reload nginx. `media-origin` must be DNS-only; `stream` and `media` are proxied.
4. Deploy the Worker (`wrangler deploy`) with its route on `media.peeky.cc/*` and set both secrets.
5. Set the API variables above and restart the API. `GET /health` on the gateway must list every configured bot.

Certificate renewal is handled by `certbot renew` from `/etc/cron.d/veil-certbot`; the deploy hook reloads nginx.

## Limits and failure modes

- MTProto bot upload limit is 2 GB; the gateway, nginx (`client_max_body_size 2g`), and API all enforce the same ceiling.
- A bot cannot read another bot's channel message. If a bot is removed or its token is revoked, all media whose key names that bot becomes unreadable; replicate or re-upload those files.
- Telegram may return `FloodWait` when a new bot session is first authorized. Sessions are persisted, so a normal restart reuses them; do not restart repeatedly while waiting.
- Cloudflare Free cache objects are capped at 512 MB, but the Worker only caches image/audio up to 25 MB. Video is streamed with Range and is not edge-cached.
- A signed URL is the authorization for reads. Treat it as a bearer secret; expiry is checked before a cache hit, and video URLs are `private, no-store`.
- The gateway is not end-to-end encrypted. Telegram and anyone with the bot tokens/channel access can read the plaintext media.

## Legacy B2 rows

Rows with `storage = 'b2'` predate the gateway. They are only readable through the legacy B2 fallback and are unavailable while the B2 download cap is exceeded. `npm --workspace @veil/api run media:migrate:telegram` moves rows that still have a local file, and now also downloads B2 objects to a temporary file, uploads them, updates the row, and deletes the B2 object only after the update. It is safe to run repeatedly. If the B2 cap resets, run it again (or schedule it) to recover the remaining rows without re-uploading them by hand.