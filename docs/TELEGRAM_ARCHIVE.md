# Telegram cold storage

Veil uses Telegram as cheap, durable object storage for old chat history. Postgres keeps the relational skeleton; Telegram keeps the payloads.

> Live attachment storage and delivery use a separate MTProto gateway; see [MEDIA_STORAGE.md](MEDIA_STORAGE.md). This document covers the Bot API history archive and its legacy media mirror.

## Why

Chat tables grow monotonically, and managed Postgres storage is the expensive part. Telegram channels allow large documents, keep them indefinitely, and expose them back to the bot by `file_id` without re-uploading. Archiving compressed segments moves most of the bytes out of Postgres while preserving history, ordering and search-by-pagination in the database.

## Lifecycle

```mermaid
sequenceDiagram
  participant W as Archive worker
  participant PG as Postgres
  participant TG as Telegram
  participant API as Read path
  W->>PG: select due messages
  W->>W: build JSON + gzip + sha256
  W->>TG: sendDocument(segment)
  TG-->>W: file_id, message_id
  W->>PG: insert archive_segments
  W->>PG: tombstone bodies, set archived_at
  API->>PG: list messages (rows keep seq, sender, timestamps)
  API->>TG: getFile + download segment
  API->>PG: none (patch bodies in memory)
  API-->>API: return hydrated messages
```

## What gets archived

A message is eligible when it is older than the cutoff, not deleted, and not already archived. The cutoff is `conversations.retention_days` when set, otherwise `ARCHIVE_AFTER_DAYS`. Deleted messages are never uploaded. Deletion of an already archived message cannot remove it from Telegram; treat the archive as immutable history.

## Segment format

The uploaded file is gzip-compressed JSON (despite the `.ndjson.gz` name, the payload is a single JSON document for v1):

```json
{
  "v": 1,
  "conversationId": "uuid",
  "fromSeq": "1200",
  "toSeq": "1399",
  "exportedAt": "2026-01-01T00:00:00.000Z",
  "messages": [
    {
      "seq": "1200",
      "id": "uuid",
      "senderId": "uuid",
      "type": "text",
      "body": { "text": "hello" },
      "createdAt": "2025-12-01T10:00:00.000Z",
      "attachments": [
        { "id": "uuid", "filename": "photo.jpg", "mime": "image/jpeg", "bytes": 12345 }
      ]
    }
  ]
}
```

The `v` field exists so the reader can evolve. The writer stops adding messages when the uncompressed budget (`ARCHIVE_BATCH_BYTES`) is reached and refuses segments that gzip above 20 MB. Telegram's Bot API accepts uploads up to 50 MB, but `getFile` only downloads up to 20 MB, so 20 MB is the safe ceiling unless you run a local Bot API server.

## Database bookkeeping

- `archive_segments`: range, message count, compressed bytes, sha256, Telegram message id, `file_id`, chat id.
- `messages.archived_at` and `messages.archive_segment_id`: tombstone marker and pointer.
- `messages.body` becomes `{"archived": true}`.
- `attachments.telegram_file_id` and `archived_at`: media offload marker.

The tombstone update and segment insert are separate statements; a crash between them can leave a segment with no tombstones (harmless, the next sweep re-uploads a duplicate range) or tombstones without bytes (bad). Run sweeps on a single instance; the code takes a Postgres advisory lock to prevent concurrent sweeps.

## Legacy instant media mirror

This Bot API mirror is only active when the MTProto gateway is not configured. It does not have to wait for the retention cutoff. When a bot is configured, `POST /v1/media` mirrors new image, video and audio uploads up to 20 MB with `sendDocument` in the background and stores the returned `file_id` on the attachment. The upload response never waits on Telegram: if Telegram is slow, down, or rejects the file, the local attachment is still usable and the archive worker can retry later.

```text
TELEGRAM_MEDIA_OFFLOAD=true   # mirror new image/video/audio uploads (default)
TELEGRAM_MEDIA_STORE=false    # keep the local copy as a cache (default)
```

With `TELEGRAM_MEDIA_STORE=false` the local file remains the fast path and Telegram is an off-site copy. With `true` the local file is deleted after a successful mirror, so Telegram becomes the only copy. Reads prefer local storage, fall back to `getFile`, and write the downloaded bytes back to the local media cache. Files above 20 MB are never mirrored because `getFile` cannot return them. Prefer the MTProto gateway for new deployments; it avoids this 20 MB ceiling and the Oracle cache.

This path is independent of `ARCHIVE_MEDIA`. The mirror handles new media; the archival worker handles old attachments that predate the mirror or were too large at upload time. Both share the same bot upload budget (~20 documents/minute per channel), so a media-heavy deployment should shard bots/channels or use object storage.

## Media offload

When `ARCHIVE_MEDIA=true` the worker also uploads each attachment as a Telegram document, stores the `file_id` on the attachment row, deletes the local file, and records `archived_at`. Downloads then fetch from Telegram and cache the bytes. Files above 20 MB are left on local disk. If Telegram fails for one attachment, the message body is still archived and the local file stays. Attachments already mirrored on upload have a `telegram_file_id` and are skipped by the archival sweep.

## Re-hydration

History reads never expose tombstones. `hydrateArchived` groups archived rows by segment, loads each segment once (Valkey key `segment:<id>`, one hour TTL), and patches `body` in memory before the response. A segment download failure leaves the tombstone body, so the client renders the message without text rather than failing the whole page.

Segment payloads are cached in Valkey to avoid repeated Telegram downloads by multiple API replicas. Cache misses fall back to Telegram; if Telegram is unreachable the read still succeeds with partial data.

## Capacity with one bot

One bot and one channel are enough for most deployments, but they share a single upload budget: about 20 documents per minute to the same channel. With the default 200-message segment that is roughly 4,000 messages per minute (about 66 per second) of archive throughput, or a few million messages per day if segments are allowed to grow toward the byte budget.

Media changes the math because every attachment is a separate document. At 20 uploads per minute a media-heavy app can archive at most ~28,800 files per day through one channel, regardless of message volume. If that is not enough, shard archives across channels/bots (the current config supports one pair) or move media to object storage.

The archive is a background tier, not the hot path. A backlog is safe: hot messages stay in Postgres and are archived on later sweeps. The local MTProto gateway avoids the Bot API 20 MB download ceiling and keeps segment uploads on the same host as the API.

## Operations

- Enable with either the classic Bot API (`TELEGRAM_BOT_TOKEN` + `TELEGRAM_ARCHIVE_CHAT_ID`) or the existing local MTProto gateway (`TELEGRAM_GATEWAY_URL` + `TELEGRAM_GATEWAY_SECRET`). The gateway path stores segments as `tg:<bot>:<message>`, writes no local media, and hydrates through the signed media Worker so Cloudflare can cache the compressed segment at the edge.
- Without either path, the worker and archive endpoints are no-ops.
- Use a **private channel** and add the bot as an administrator with posting rights.
- `TELEGRAM_ARCHIVE_CHAT_ID` accepts the numeric id (`-100...`) or a public `@channelusername`.
- Run a one-off sweep: `npm run archive:once`. The long-running worker uses `ARCHIVE_CRON_MS`.
- `POST /v1/archive/check` verifies the bot and chat configuration.
- `GET /v1/archive/status` and `/v1/conversations/:id/archive/stats` expose counts and bytes for dashboards.
- Manual per-conversation sweep: `POST /v1/conversations/:id/archive`.

## Limits and caveats

- **Not end-to-end encrypted** and not client-side encrypted: the server uploads plaintext JSON and mirrored media to Telegram. Anyone with the bot token and channel access can read it. For stronger guarantees, encrypt segments client-side or with a KMS-held key before upload.
- Telegram Bot API limits: 50 MB upload, 20 MB download via `getFile`, and roughly 20 messages per minute to one channel. Veil caps files at 20 MB and archives in batches.
- `file_id` values are bot-specific. Restoring the archive with a different bot requires re-deriving access (the files remain, but old ids may not resolve).
- Deleted messages cannot be purged from already-uploaded segments.
- Hydration adds latency to reads of archived ranges (one Telegram round trip per segment, then cached).
- Segments are immutable. Editing an archived message in Postgres would not update the archive.
- Clearing `TELEGRAM_BOT_TOKEN` or the chat id after archiving disables hydration, so archived messages render as empty tombstones until the credentials are restored. Keep the configuration for as long as the archive matters.
