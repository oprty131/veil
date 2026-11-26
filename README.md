# Veil

Veil is a private, self-hosted chat app for iOS, Android, macOS, and Windows. It is native on every platform: SwiftUI on Apple, Jetpack Compose on Android, and WPF on Windows, all sharing one Rust client core. There is no Electron, React Native, or Tauri shell. The Windows WPF app embeds WebView2 only for its Chromium WebRTC call surface.

Messages stay in PostgreSQL for a configurable hot window, then older history is compressed into Telegram archive segments. Live attachments are stored as Telegram documents and delivered through signed Cloudflare URLs; the API re-hydrates archived messages transparently, so the UI can keep scrolling without knowing where the bytes live.

## What is here

- **Direct messages only** in the native apps, with unread counts, typing indicators, read receipts, presence, local history, and people/message search.
- **Attachments** for images, video, audio, and files. Images render inline, videos play inline, and files open in the platform viewer. Media is authenticated; clients cache it locally, while the server keeps no media cache.
- **One shared Rust core** for HTTP, JWT refresh, WebSocket realtime, uploads/downloads, and the media cache.
- **Native UI on each platform** with a dark violet Veil identity and a focused, Discord-like conversation rail.
- **Telegram storage** for old messages and all new attachments, with signed Cloudflare delivery and no server-side media cache.
- **A browser client** at `/` for quick access and administration. It still includes the server/channel workspace; the native clients intentionally hide non-DM conversations.
- **Voice and video calls** on Android, iOS, macOS, and Windows through a small Pion SFU on Oracle. Signaling rides the Instabox WebSocket; media uses direct UDP with TURN/TLS fallback. Screen sharing is still being finished.

## Architecture

```mermaid
flowchart LR
  subgraph Apple
    A[SwiftUI app]
    AC[VeilCore.framework]
  end
  subgraph Android
    B[Compose app]
    BC[JNI bridge]
  end
  subgraph Windows
    C[WPF app]
    CC[P/Invoke bridge]
  end
  RC[Shared Rust core]
  A --> AC --> RC
  B --> BC --> RC
  C --> CC --> RC
  RC <-->|HTTPS + WebSocket| API[Fastify API]
  API <--> PG[(PostgreSQL)]
  API <--> VK[(Valkey)]
  API -->|media upload| GW[Telegram media gateway / Oracle]
  API -->|archive segments| TG[Telegram Bot API]
  GW -->|media| TGM[(Private Telegram channel)]
  RC -->|signed reads| CF[Cloudflare media Worker]
  CF --> GW
```

The core exposes a small JSON command/event C ABI:

```c
void *veil_core_create(const char *app_dir, veil_event_cb callback, void *context);
char *veil_core_command(void *core, const char *request);
void veil_core_free_string(char *value);
void veil_core_destroy(void *core);
```

A request is `{ "id", "cmd", "args" }`; the blocking reply is `{ "id", "ok", "data", "error" }`. Realtime events arrive on the callback as `{ "event", "data" }`. This keeps the platform bridges small and lets each UI use its own language and concurrency model.

| Platform | UI | Bridge | Core artifact |
| --- | --- | --- | --- |
| iOS / macOS | SwiftUI | Swift + Objective-C header | `libveil_core.a` |
| Android | Kotlin + Jetpack Compose | JNI | `libveil_core.so` |
| Windows | C# + WPF | P/Invoke | `veil_core.dll` |

## Repository layout

```text
apps/api                 Fastify API, SQL migrations, workers, browser client
apps/apple               Swift package, XcodeGen project, SwiftUI views
apps/android             Gradle project, Compose views, JNI wrapper
apps/windows             WPF project, P/Invoke wrapper, DPAPI session store
apps/telegram-gateway    FastAPI + Telethon MTProto media gateway (Oracle)
cloudflare/media-worker  Signed Cloudflare media edge
native/veil-core         Shared Rust client core and C ABI
native/build-*           Platform core builds
packages/protocol        Shared REST/WS DTOs and zod inputs
docs/                    Architecture, archive and call notes
```

## Backend quick start

Requirements: Node 22.12+, npm 10+, and PostgreSQL + Valkey reachable from the API. The managed database expects TLS; keep the supplied CA at `apps/api/certs/veil-ca.pem` and set `PGSSLROOTCERT` as shown in `.env.example`.

```bash
npm install
cp .env.example .env
# fill DATABASE_URL, JWT_SECRET, and optionally VALKEY_URL / Telegram / media / SFU / TURN
npm run migrate
npm run seed
npm run dev
```

The API listens on `http://localhost:8080` by default. Health checks are `GET /healthz` and `GET /readyz`.

Demo accounts created by the seed script are printed to the console. For local development the seed defaults are `ui_alice_0cq9` / `password-123` and `ui_bob_0cq9` / `password-123`.

## Build the shared core

Rust 1.80+ is required. Check the core on any host:

```bash
npm run native:check
```

### Apple

Requires **iOS 17+** or **macOS 14+**. A build side-loaded onto iOS 16 is unsupported and can crash during launch because the embedded WebRTC framework and SwiftUI APIs require the newer deployment target. On macOS with Xcode 16+ and XcodeGen:

```bash
rustup target add aarch64-apple-ios aarch64-apple-ios-sim x86_64-apple-ios x86_64-apple-darwin aarch64-apple-darwin
cd apps/apple
xcodegen generate
open Veil.xcodeproj
```

Select the `VeilIOS` or `VeilMac` scheme. The `VeilCore` framework runs `native/build-apple.sh` as a pre-build step and places `libveil_core.a` in `apps/apple/Libraries/<platform>/`.

The built app connects to the hosted Veil server (`https://8080-agqv2zoicohhkuiewqaxqlarxq.instabox.tech`) by default. Local development can still point a debug build at a LAN or localhost server through `VeilAPIURL`; the release UI does not ask people to configure a server.

### Android

Install Android Studio (or the command-line SDK) and an NDK, then:

```bash
rustup target add aarch64-linux-android armv7-linux-androideabi x86_64-linux-android i686-linux-android
ANDROID_NDK_HOME=$HOME/Android/Sdk/ndk/27.0.12077973 ./native/build-android.sh
cd apps/android
./gradlew assembleDebug
```

The script writes JNI libraries to `apps/android/app/src/main/jniLibs/<abi>/libveil_core.so`. Debug builds use the application id suffix `.debug`; the FileProvider authority follows the application id.

The built app connects to the hosted Veil server (`https://8080-agqv2zoicohhkuiewqaxqlarxq.instabox.tech`) by default. The emulator fallback remains available for local debug builds, but the release UI does not ask people to configure a server.

### Windows

Install the .NET 8 SDK, Rust, and the Visual Studio C++ build tools, then from PowerShell:

```powershell
.\native\build-windows.ps1
dotnet build apps\windows\Veil.Windows\Veil.Windows.csproj -c Release
dotnet run --project apps\windows\Veil.Windows\Veil.Windows.csproj
```

The core is built for `x86_64-pc-windows-msvc` and copied to `apps/windows/Veil.Windows/native/veil_core.dll`, next to `Veil.exe`. Sessions are protected with Windows DPAPI under `%LocalAppData%\Veil`. The default server is `https://8080-agqv2zoicohhkuiewqaxqlarxq.instabox.tech`.

## Native client notes

- **Direct messages only.** The Rust core filters `GET /v1/conversations` to `kind == "direct"`; older server/channel rows stay available to the browser client but never appear in the native apps.
- **Server identity.** Device platform values `macos` and `windows` are accepted by the API and recorded in the `devices` table.
- **Realtime envelope.** The backend sends frames such as `{"t":"message.new","message":{...}}`. The Rust core emits `{"event":"message.new","data":{"t":"message.new","message":{...}}}`. All native clients unwrap `data.message`.
- **Sessions.** Apple stores the session in Keychain only, Android uses EncryptedSharedPreferences, and Windows uses DPAPI. If secure storage is unavailable, the app requires a fresh sign-in rather than writing tokens to plaintext preferences.
- **Media.** The Rust core downloads authenticated media into the app cache and returns a local path. UI layers never put bearer tokens in image URLs.
- **Archive IDs.** PostgreSQL returns `bigint` as a string. `ArchiveRun.id` is a string in every native model so archive status decoding does not fail.

## API surface

The API is versioned under `/v1`:

- `/v1/auth/*` register, login, refresh, logout
- `/v1/conversations/*` list, open, messages, read, typing, direct creation
- `/v1/media/*` authenticated upload/download
- `/v1/users/*` profile and people search
- `/v1/search` message search
- `/v1/archive/status` archive telemetry
- `/v1/calls/*` call lifecycle, ICE, Pion SFU tokens
- `/v1/ws` authenticated WebSocket

Message sends are idempotent on `(conversation_id, sender_id, clientId)`. The WebSocket carries `message.new`, `message.ack`, `message.updated`, `typing`, `read`, `presence`, and call frames.

## Telegram cold storage

When `TELEGRAM_BOT_TOKEN` and `TELEGRAM_ARCHIVE_CHAT_ID` are set, the archive worker gzips older message ranges into versioned JSON documents and uploads them with `sendDocument`. Bodies are replaced by tombstones; reads hydrate them back transparently. Live media goes through a local Telegram gateway (with Oracle fallback): files up to 49 MiB use the Bot API fast path, larger files use MTProto up to 2 GB, and no gateway keeps a media cache. Small videos and images can be cached by Cloudflare; apps also keep a bounded local image/file cache. See [docs/MEDIA_STORAGE.md](docs/MEDIA_STORAGE.md).

## Calls

Calls use a Pion SFU on Oracle for media, documented in [docs/CALLS.md](docs/CALLS.md). The Instabox API and WebSocket carry call lifecycle and SDP/ICE signaling; the API forwards SDP to the SFU over HTTPS and the SFU posts events back. Android, iOS, macOS, and Windows have native call UI. TURN over TLS on 443 is configured as the restrictive-network fallback because the Oracle UDP ingress range is not opened. STUN ICE entries carry no credentials; native clients only set username/password when non-empty (the old Android constructor threw `username == null`).

## Tests

```bash
npm test                  # API integration suite (needs Postgres/Valkey)
npm run native:check      # Rust core type check
npm run native:test       # live core smoke test (needs API on :8080)
```

The API suite covers auth, messaging, idempotency, media, realtime, calls, archive, servers, and input validation. The Rust smoke test exercises login, conversation list, open, send, and delete through the same core used by the apps.

## Security notes

- No end-to-end encryption. The server can read messages and archive contents.
- Use a private Telegram channel and a dedicated bot for archives.
- Serve the API over HTTPS outside localhost. Native clients allow cleartext only for local development.
- Keep `.env` out of version control. The supplied CA certificate is public.
- Registration is open by default; disable or protect it before exposing the server publicly.

## Known limitations

- Screen sharing is still pending on all native clients. iOS screen sharing will also need a Broadcast Upload Extension.
- The legacy Bot API archive is capped at 20 MB per segment. Live media goes through the MTProto gateway and supports up to 2 GB.
- There is no message editing UI, though the API supports edits.
- The browser client retains the server/channel workspace; the native apps are DM-only by design.

## Docs

- [Architecture](docs/ARCHITECTURE.md)
- [Telegram cold storage](docs/TELEGRAM_ARCHIVE.md)
- [Media storage and delivery](docs/MEDIA_STORAGE.md)
- [Calls](docs/CALLS.md)
