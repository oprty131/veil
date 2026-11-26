# Architecture

## Overview

```mermaid
flowchart LR
  subgraph Clients
    A[SwiftUI iOS / macOS]
    B[Jetpack Compose Android]
    C[WPF Windows]
    RC[Shared Rust core]
  end
  A --> RC
  B --> RC
  C --> RC
  RC <-->|HTTPS + WebSocket| API[Fastify API]
  API <--> PG[(PostgreSQL)]
  API <--> VK[(Valkey)]
  API -->|media upload| LGW[Local Telegram gateway]
  API -.->|fallback| GW[Telegram gateway on Oracle]
  API -->|archive segments| TG[Telegram Bot API]
  LGW -->|Bot API / MTProto| TGM[(Private Telegram channel)]
  GW -->|Bot API / MTProto| TGM
  RC -->|signed reads| CF[Cloudflare media Worker]
  CF --> GW
  API -->|HTTPS signaling| SFU[Pion SFU on Oracle]
  SFU -->|callback| API
  SFU <-->|TURN/TLS fallback| TURN[coturn on Oracle]
```

The API is the only component that talks to Postgres, Valkey, the Telegram gateway, and Telegram. The SFU only exchanges signaling with the API over HTTPS and media with clients; it never exposes a public WebSocket. Native clients hold no database credentials; everything goes through the Rust core's authenticated REST and WebSocket calls.

## Components

### apps/api

- **Fastify server** (`src/server.ts`): CORS, multipart, WebSocket, error handling, routes, graceful close.
- **Routes** (`src/routes`): auth, users, conversations, messages, media, calls, misc (health, push, archive status).
- **Services**: business logic and SQL. Messages own seq ordering, receipts, hydration; archive owns segments and sweeps; calls own lifecycle and tokens.
- **Realtime** (`src/realtime`): a hub that maps user -> sockets and fans frames out locally and through the cache bus; the WS route authenticates, registers, handles client frames and heartbeats.
- **Workers**: archive sweep on an interval (no-op without Telegram credentials), plus a manual CLI.
- **DB**: pg pool with TLS, a tiny migration runner, SQL migrations.

### native/veil-core

- **API client**: HTTP, single-flight token refresh, uploads/downloads, and a bounded 512 MB read-through media cache with oldest-first eviction.
- **Realtime**: authenticated `/v1/ws` connection with ping/pong, reconnect/backoff, and event emission.
- **C ABI**: blocking JSON commands plus a callback for `{event, data}` frames.
- **Platform bridges**: JNI on Android, a C header for Apple, and P/Invoke on Windows.

### apps/apple

- **VeilCore**: Swift `Codable` models, Keychain session store, core client, and app model.
- **VeilUI**: SwiftUI auth, conversation rail, message list, composer, media, search, and settings.
- **Schemes**: `VeilIOS` and `VeilMac`, with a pre-build step that compiles the Rust static library.

### apps/android

- **Core**: Kotlin serialization models and a JNI wrapper over `libveil_core.so`.
- **data**: EncryptedSharedPreferences session store and a Compose `ViewModel` owning conversations, message pages, uploads, search, and realtime events.
- **ui**: Jetpack Compose auth, chat, message bubbles, media, search/settings sheets, and the Veil theme.

### apps/windows

- **Core**: P/Invoke bridge, DPAPI session store, and an observable WPF app model.
- **Views**: custom-chrome shell, splash, auth, chat, search, settings, and failure screens.
- **Native library**: `veil_core.dll` copied next to `Veil.exe`.

### packages/protocol

DTO types and zod input schemas shared by the API and the browser client. Native clients mirror the same wire shapes in Rust and platform models.

## Data model

| Table | Role |
| --- | --- |
| users | account, handle, display name, scrypt hash |
| devices | one row per installed app instance |
| sessions | refresh-token hash, expiry, revocation, device binding |
| servers | workspace wrapper for channels; the default **Veil** server is seeded |
| server_members | server-level membership (channels still use conversation membership) |
| channels | named text channel inside a server, one-to-one with a conversation |
| conversations | direct/group/channel, title, `direct_key` uniqueness, retention override, last message pointers |
| conversation_members | membership, role, last read/delivered seq, mute |
| messages | global bigint `seq`, UUID id, client id for idempotency, jsonb body, soft delete, archive tombstone pointer |
| attachments | file metadata, storage kind, Telegram `tg:<bot>:<message>` key, sha256, legacy file id |
| reactions | per-message emoji reactions |
| calls / call_participants | call lifecycle, provider, room name, per-user state |
| blocks | user blocking |
| push_tokens | legacy Expo push tokens per device (native push is not wired) |
| archive_segments | one Telegram document per conversation range, with byte size and sha256 |
| archive_runs | sweep audit log |

Messages use a bigint identity `seq` for total ordering and pagination; the UUID `id` is what clients reference. Uniqueness on `(conversation_id, sender_id, client_id)` makes retries safe.

Channels are modeled as conversations with a row in `channels`. That keeps messaging, media, receipts, search and calls on one code path while the browser UI can group conversations into a server. The native clients filter the conversation list to direct messages, so server/channel rows remain reachable from the browser client without appearing in the apps. `GET /v1/servers` lazily inserts the default server, its channels and the caller's memberships on first use.

## Request lifecycle

### Auth

1. `POST /v1/auth/register|login` verifies the password (scrypt) and creates a device row plus a session row.
2. The response contains a 15-minute HS256 access token (`sub`, `sid`, `did`) and a 60-day opaque refresh token. Only the SHA-256 of the refresh token is stored.
3. `POST /v1/auth/refresh` rotates the refresh token inside a transaction and issues a new access token.
4. `POST /v1/auth/logout` revokes the session and drops the refresh hash. Revoked sessions are also cached so WebSocket connections can be cut.

### Sending a message

1. The UI supplies a `clientId`; the Rust core sends the message and the native view renders the authoritative reply.
2. `POST /v1/conversations/:id/messages` inserts the row (or returns the existing row for a repeated `clientId`), bumps `last_message_seq`, and fan-outs `message.new` to online members.
3. The author also receives `message.ack` with the authoritative row.
4. Recipients send `POST /:id/read`; the server stores the high-water mark and broadcasts `read`.

### Realtime

The client opens `wss://.../v1/ws?token=...`. The server verifies the access token and session, registers the socket, marks presence online, and sends `ready`. Frames are JSON objects with a `t` discriminator:

| Direction | Frame |
| --- | --- |
| server -> client | `ready`, `pong`, `error` |
| server -> client | `message.new`, `message.ack`, `message.updated` |
| server -> client | `typing`, `read`, `presence` |
| server -> client | `call.ring`, `call.state`, `call.signal` |
| client -> server | `ping`, `typing`, `read`, `call.signal` |

Fan-out uses a Valkey pub/sub channel with a per-instance id so every API replica delivers to its own sockets without duplicate local sends. Presence keys carry a TTL refreshed by heartbeats. Without Valkey the same interface is served in-process, which is correct for a single instance only.

The Rust core reconnects with exponential backoff and refreshes the access token before reconnecting. It emits the backend frame unchanged, wrapped in `{event, data}`, so each native UI unwraps frames such as `data.message`.

## Media

Uploads use multipart (`POST /v1/media`). The API streams the file to a temporary local spool, checks the size limit, hashes it, and uploads it to the local Telegram gateway on `127.0.0.1:8789`, retrying Oracle if that fails. Files up to 49 MiB use Bot API `sendDocument`; larger files use Telethon MTProto up to 2 GB. The spool is removed after the gateway acknowledges the channel message; Telegram is the only durable copy and neither gateway keeps a media cache. Legacy B2 remains a fallback only for rows created before the gateway.

Download (`GET /v1/media/:id`) requires authentication and redirects Telegram-backed rows to a signed Cloudflare URL. Images, audio and videos up to 50 MB can be cached at the edge; larger videos stream directly with HTTP Range and are not cached. The Rust core downloads images/files to a bounded 512 MB app cache and returns a local path, so native views never put bearer tokens in URLs; video players stream the signed URL directly. The browser fetches media with the bearer token and creates an object URL. See [MEDIA_STORAGE.md](MEDIA_STORAGE.md).

## Archive integration

The archive service is deliberately boring SQL:

1. Select non-deleted, non-archived messages older than the cutoff (per-conversation override or global).
2. Build a versioned JSON payload, gzip it, hash it, and upload it to Telegram.
3. Insert an `archive_segments` row and tombstone bodies in one update.
4. Re-hydrate on read by grouping rows by segment, downloading each segment once (Valkey cached) and patching bodies in memory.

See [TELEGRAM_ARCHIVE.md](TELEGRAM_ARCHIVE.md).

## Failure modes

- **Valkey down**: API falls back to in-process pub/sub; presence and rate limits degrade but messaging works.
- **Telegram down**: sweeps fail and are retried; reads of already-archived messages cannot hydrate until it recovers. Hot messages are unaffected.
- **Pion SFU down**: call ringing and lifecycle still work, but media joins fail and surface an error. The API advertises `mesh` when `SFU_URL` is absent; native clients require `sfu`.
- **Database down**: `/readyz` returns 503; the API cannot serve state.
- **Client offline**: the native clients keep already-loaded history on screen and reconnect automatically; there is no persistent outbox yet.

## Security model

- TLS to Postgres and Valkey; TLS to the API via the reverse proxy in production.
- No end-to-end encryption. The server can read messages and archive contents.
- Access tokens are short-lived; refresh tokens are opaque, hashed at rest, rotated, and revocable per session.
- Media and message routes enforce conversation membership.
- Rate limits are enforced in Valkey where available.
- Telegram archives are as private as the bot token and channel; use a dedicated bot and a private channel.
