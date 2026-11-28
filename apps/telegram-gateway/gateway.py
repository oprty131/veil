from __future__ import annotations

import asyncio
import base64
import hashlib
import hmac
import json
import logging
import os
import re
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request
import uuid
from contextlib import asynccontextmanager
from dataclasses import dataclass, field
from pathlib import Path
from typing import AsyncIterator, Optional
from urllib.parse import unquote

from fastapi import FastAPI, HTTPException, Request, Response
from fastapi.responses import JSONResponse, StreamingResponse
from telethon import TelegramClient
from telethon.errors import FileReferenceExpiredError, FloodWaitError
from telethon.sessions import StringSession
from telethon.tl.types import DocumentAttributeFilename, MessageMediaDocument, MessageMediaPhoto

log = logging.getLogger("veil-telegram")
logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")

ENV_PATH = Path(os.environ.get("TELEGRAM_ENV", "/etc/veil/telegram.env"))
MAX_UPLOAD = int(os.environ.get("TELEGRAM_GATEWAY_MAX_UPLOAD", str(2 * 1024 * 1024 * 1024)))
BOT_API_MAX = int(os.environ.get("TELEGRAM_BOT_API_UPLOAD_MAX", str(49 * 1024 * 1024)))
BOT_API_DISABLED = os.environ.get("TELEGRAM_BOT_API_DISABLE", "").lower() in {"1", "true", "yes"}
CHUNK = 512 * 1024
META_TTL = 3600.0
META_CACHE_MAX = 4096
DOWNLOAD_CONCURRENCY = max(2, int(os.environ.get("TG_DOWNLOAD_CONCURRENCY", "16") or "16"))
SESSION_DIR = Path(os.environ.get("TELEGRAM_SESSION_DIR", "/var/lib/veil-telegram"))
SESSION_DIR.mkdir(parents=True, exist_ok=True)
UUID = re.compile(r"^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$", re.I)
KEY_RE = re.compile(r"^tg:(-?[0-9]+):([0-9]+)$")


def load_env(path: Path) -> dict[str, str]:
    values: dict[str, str] = {}
    for raw in path.read_text().splitlines():
        line = raw.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        key, value = line.split("=", 1)
        values[key.strip()] = value.strip().strip('"')
    return values


ENV = load_env(ENV_PATH)
API_ID = int(ENV["TELEGRAM_API_ID"])
API_HASH = ENV["TELEGRAM_API_HASH"]
CHAT_ID = int(ENV["TELEGRAM_CHANNEL_ID"])
TOKENS = [part for part in re.split(r"[,\s]+", ENV.get("TELEGRAM_BOT_TOKENS", "")) if part]
MEDIA_SECRET = ENV["MEDIA_SIGNING_SECRET"]
ORIGIN_SECRET = ENV["TELEGRAM_ORIGIN_SECRET"]


def b64url(data: bytes) -> str:
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode()


def check_signed(attachment_id: str, query: dict[str, str]) -> bool:
    key = query.get("k", "")
    mime = query.get("t", "application/octet-stream")
    filename = query.get("n", "file")
    raw_exp = query.get("e", "")
    signature = query.get("s", "")
    if not key or not raw_exp or not signature:
        return False
    try:
        exp = int(raw_exp)
    except ValueError:
        return False
    if exp < int(time.time()):
        return False
    payload = json.dumps([attachment_id, key, mime, filename, exp], separators=(",", ":"), ensure_ascii=False)
    expected = b64url(hmac.new(MEDIA_SECRET.encode(), payload.encode(), hashlib.sha256).digest())
    return hmac.compare_digest(expected, signature)


@dataclass
class Bot:
    token: str
    bot_id: int
    username: str
    client: TelegramClient
    entity: object
    sem: asyncio.Semaphore = field(default_factory=lambda: asyncio.Semaphore(DOWNLOAD_CONCURRENCY))
    active_uploads: int = 0
    healthy: bool = True


@dataclass
class Meta:
    message_id: int
    size: int
    mime: str
    filename: str
    media: object
    fetched_at: float


bots: list[Bot] = []
bots_by_id: dict[int, Bot] = {}
meta_cache: dict[tuple[int, int], Meta] = {}
upload_index = 0


def filename_for(message) -> str:
    document = getattr(message, "document", None)
    if document is not None:
        for attr in document.attributes:
            if isinstance(attr, DocumentAttributeFilename):
                return attr.file_name
    return "file"


async def start_bots() -> None:
    for token in TOKENS:
        token_id = hashlib.sha256(token.encode()).hexdigest()[:24]
        session_path = SESSION_DIR / (token_id + ".session")
        session = StringSession(session_path.read_text().strip()) if session_path.exists() and session_path.read_text().strip() else StringSession()
        client = TelegramClient(
            session,
            API_ID,
            API_HASH,
            device_model="Veil Media",
            system_version="1.0",
            app_version="1.0",
            lang_code="en",
            system_lang_code="en",
            connection_retries=5,
            retry_delay=2,
            timeout=30,
            flood_sleep_threshold=30,
        )
        try:
            await client.start(bot_token=token)
            me = await client.get_me()
            entity = await client.get_entity(CHAT_ID)
            bot = Bot(token=token, bot_id=int(me.id), username=me.username or str(me.id), client=client, entity=entity)
            bots.append(bot)
            bots_by_id[bot.bot_id] = bot
            try:
                session_path.write_text(client.session.save())
                session_path.chmod(0o600)
            except Exception:
                log.exception("could not persist bot session")
            log.info("bot ready id=%s username=%s channel=%s", bot.bot_id, bot.username, getattr(entity, "title", CHAT_ID))
        except Exception:
            log.exception("bot startup failed")
            await client.disconnect()
    if not bots:
        raise RuntimeError("no Telegram bot could connect")


async def stop_bots() -> None:
    for bot in bots:
        await bot.client.disconnect()


def check_upload_token(query: dict[str, str]) -> bool:
    user = query.get("u", "")
    raw_exp = query.get("e", "")
    signature = query.get("s", "")
    if not user or not raw_exp or not signature:
        return False
    try:
        exp = int(raw_exp)
    except ValueError:
        return False
    if exp < int(time.time()):
        return False
    payload = json.dumps(["upload", user, exp], separators=(",", ":"), ensure_ascii=False)
    expected = b64url(hmac.new(MEDIA_SECRET.encode(), payload.encode(), hashlib.sha256).digest())
    return hmac.compare_digest(expected, signature)


def require_origin(request: Request) -> None:
    supplied = request.headers.get("x-veil-origin-secret", "")
    if hmac.compare_digest(supplied, ORIGIN_SECRET):
        return
    # Mobile clients use a short-lived signed upload ticket so large files can
    # bypass the API host's small request proxy and go straight to Oracle.
    if check_upload_token(dict(request.query_params)):
        return
    raise HTTPException(status_code=403, detail="forbidden")


def choose_upload_bot() -> Bot:
    global upload_index
    if not bots:
        raise HTTPException(status_code=503, detail="no bots")
    ordered = [bots[(upload_index + i) % len(bots)] for i in range(len(bots))]
    upload_index = (upload_index + 1) % len(bots)
    return min(ordered, key=lambda b: b.active_uploads)


async def resolve_meta(bot: Bot, message_id: int, force: bool = False) -> Meta:
    cache_key = (bot.bot_id, message_id)
    existing = meta_cache.get(cache_key)
    now = time.time()
    if existing and not force and now - existing.fetched_at < META_TTL:
        return existing
    message = await bot.client.get_messages(bot.entity, ids=message_id)
    if not message or not message.media:
        raise HTTPException(status_code=404, detail="media not found")
    document = getattr(message, "document", None)
    if document is not None:
        size = int(document.size or 0)
        mime = document.mime_type or "application/octet-stream"
    elif isinstance(message.media, MessageMediaPhoto):
        sizes = [s for s in (message.photo.sizes if message.photo else []) if getattr(s, "size", None)]
        size = max((int(s.size) for s in sizes), default=0)
        mime = "image/jpeg"
    else:
        raise HTTPException(status_code=404, detail="unsupported media")
    if size <= 0:
        raise HTTPException(status_code=404, detail="empty media")
    meta = Meta(message_id=message_id, size=size, mime=mime, filename=filename_for(message), media=message.media, fetched_at=now)
    meta_cache[cache_key] = meta
    if len(meta_cache) > META_CACHE_MAX:
        oldest = sorted(meta_cache, key=lambda k: meta_cache[k].fetched_at)[: len(meta_cache) - META_CACHE_MAX]
        for k in oldest:
            meta_cache.pop(k, None)
    return meta


def range_for(value: str | None, size: int) -> tuple[int, int] | None:
    if not value:
        return None
    match = re.fullmatch(r"bytes=(\d*)-(\d*)", value.strip())
    if not match or (not match.group(1) and not match.group(2)):
        raise HTTPException(status_code=416, detail="invalid range", headers={"content-range": f"bytes */{size}"})
    start_s, end_s = match.group(1), match.group(2)
    if not start_s:
        suffix = int(end_s)
        if suffix <= 0:
            raise HTTPException(status_code=416, detail="invalid range", headers={"content-range": f"bytes */{size}"})
        start = max(0, size - suffix)
        end = size - 1
    else:
        start = int(start_s)
        end = int(end_s) if end_s else size - 1
        end = min(end, size - 1)
    if start >= size or end < start:
        raise HTTPException(status_code=416, detail="invalid range", headers={"content-range": f"bytes */{size}"})
    return start, end


def response_headers(meta: Meta, start: int, end: int, ranged: bool) -> dict[str, str]:
    safe_name = re.sub(r'[\r\n"\\]', "_", meta.filename).strip() or "file"
    headers = {
        "content-type": meta.mime,
        "content-length": str(end - start + 1),
        "content-disposition": f'inline; filename="{safe_name}"',
        "accept-ranges": "bytes",
        "cache-control": "public, max-age=604800, immutable",
        "etag": f'"tg-{meta.message_id}-{meta.size}"',
        "x-content-type-options": "nosniff",
    }
    if ranged:
        headers["content-range"] = f"bytes {start}-{end}/{meta.size}"
    return headers


async def stream_range(bot: Bot, meta: Meta, start: int, length: int) -> AsyncIterator[bytes]:
    remaining = length
    offset = start
    refreshed = False
    while remaining > 0:
        try:
            async with bot.sem:
                async for chunk in bot.client.iter_download(
                    meta.media,
                    offset=offset,
                    limit=remaining,
                    file_size=meta.size,
                    chunk_size=CHUNK,
                    request_size=CHUNK,
                ):
                    if not chunk:
                        continue
                    if len(chunk) > remaining:
                        chunk = chunk[:remaining]
                    remaining -= len(chunk)
                    offset += len(chunk)
                    if chunk:
                        yield chunk
                    if remaining <= 0:
                        return
            return
        except FileReferenceExpiredError:
            if refreshed or offset != start:
                raise
            refreshed = True
            meta = await resolve_meta(bot, meta.message_id, force=True)




def _bot_api_upload_blocking(token: str, path: str, filename: str, mime: str, caption: str) -> int:
    boundary = "----veil" + uuid.uuid4().hex
    safe_name = "".join("_" if c in "\r\n\"" else c for c in filename)

    fields = [
        f"--{boundary}\r\nContent-Disposition: form-data; name=\"chat_id\"\r\n\r\n{CHAT_ID}\r\n".encode(),
        f"--{boundary}\r\nContent-Disposition: form-data; name=\"caption\"\r\n\r\n{caption}\r\n".encode(),
        f"--{boundary}\r\nContent-Disposition: form-data; name=\"document\"; filename=\"{safe_name}\"\r\nContent-Type: {mime}\r\n\r\n".encode(),
    ]
    with open(path, "rb") as handle:
        payload = b"".join(fields) + handle.read() + f"\r\n--{boundary}--\r\n".encode()
    request = urllib.request.Request(
        f"https://api.telegram.org/bot{token}/sendDocument",
        data=payload,
        headers={"content-type": f"multipart/form-data; boundary={boundary}"},
    )
    with urllib.request.urlopen(request, timeout=30 * 60) as response:
        result = json.loads(response.read().decode())
    if not result.get("ok"):
        raise RuntimeError(result.get("description", "bot api upload failed"))
    return int(result["result"]["message_id"])


async def bot_api_upload(bot: Bot, path: str, filename: str, mime: str, caption: str) -> int:
    """Upload small media through the Bot API HTTP endpoint.

    The Bot API is materially faster than a single MTProto upload from some
    hosts, and Telegram treats the resulting message exactly like one sent by
    Telethon: the same bot owns it, so either gateway can read it back later.
    Larger files still use MTProto because the Bot API caps uploads at 50 MB.
    """
    return await asyncio.to_thread(_bot_api_upload_blocking, bot.token, path, filename, mime, caption)


@asynccontextmanager
async def lifespan(app: FastAPI):
    await start_bots()
    yield
    await stop_bots()


COBALT_URL = os.environ.get("VEIL_COBALT_URL", "http://127.0.0.1:9000").rstrip("/")
EMBED_DIR = Path(os.environ.get("VEIL_EMBED_DIR", "/var/lib/veil-telegram/embed"))
EMBED_PUBLIC_BASE = os.environ.get("VEIL_EMBED_PUBLIC_BASE", "https://media-origin.peeky.cc/embed").rstrip("/")
EMBED_MAX_BYTES = int(os.environ.get("VEIL_EMBED_MAX_BYTES", str(260 * 1024 * 1024)))
EMBED_ALLOWED = {
    "youtube.com", "youtu.be", "tiktok.com", "instagram.com", "twitter.com", "x.com",
    "reddit.com", "redd.it", "facebook.com", "fb.watch", "vimeo.com", "dailymotion.com",
    "dai.ly", "twitch.tv", "soundcloud.com", "pinterest.com", "bilibili.com",
    "snapchat.com", "tumblr.com", "ok.ru", "rutube.ru", "streamable.com", "loom.com", "bsky.app",
}
_embed_locks: dict[str, asyncio.Lock] = {}


def _cobalt_forward(path: str, query: str, method: str, headers: dict, body: bytes):
    target = COBALT_URL + "/" + path
    if query:
        target += "?" + query
    request = urllib.request.Request(target, data=body if method not in ("GET", "HEAD") else None, method=method)
    for name in ("accept", "content-type", "range", "authorization"):
        value = headers.get(name)
        if value:
            request.add_header(name, value)
    try:
        upstream = urllib.request.urlopen(request, timeout=120)
        status = upstream.status
    except urllib.error.HTTPError as error:
        upstream = error
        status = error.code
    allowed = {"content-type", "content-length", "content-range", "accept-ranges", "cache-control"}
    out = {k: v for k, v in upstream.headers.items() if k.lower() in allowed}

    def chunks():
        try:
            while True:
                piece = upstream.read(256 * 1024)
                if not piece:
                    break
                yield piece
        finally:
            upstream.close()

    return StreamingResponse(chunks(), status_code=status, headers=out)


app = FastAPI(title="Veil Telegram Media Gateway", lifespan=lifespan)



@app.post("/internal/embed")
async def embed_media(request: Request):
    """Resolve a social link with cobalt and cache the file for range playback.

    Cobalt's tunnel is a one-shot stream without seek support, which made
    phones report "unplayable". Downloading once and serving the mp4 with
    range requests fixes playback, seeking and poster extraction.
    """
    require_origin(request)
    body = await request.json()
    url = str(body.get("url") or "").strip()
    if not url.startswith(("http://", "https://")):
        raise HTTPException(status_code=400, detail="bad url")
    host = (urllib.parse.urlsplit(url).hostname or "").lower().removeprefix("www.")
    if not any(host == entry or host.endswith("." + entry) for entry in EMBED_ALLOWED):
        raise HTTPException(status_code=400, detail="unsupported host")

    digest = hashlib.sha256(url.encode()).hexdigest()[:32]
    EMBED_DIR.mkdir(parents=True, exist_ok=True)
    target = EMBED_DIR / (digest + ".mp4")
    public = EMBED_PUBLIC_BASE + "/" + target.name
    if target.exists() and target.stat().st_size > 0:
        return {"url": public, "bytes": target.stat().st_size, "cached": True}

    lock = _embed_locks.setdefault(digest, asyncio.Lock())
    async with lock:
        if target.exists() and target.stat().st_size > 0:
            return {"url": public, "bytes": target.stat().st_size, "cached": True}
        resolved = await asyncio.to_thread(
            _cobalt_resolve, {"url": url, "videoQuality": "1080", "youtubeVideoCodec": "h264"}
        )
        if not resolved:
            raise HTTPException(status_code=502, detail="could not resolve that link")
        data = await asyncio.to_thread(_download_capped, resolved, EMBED_MAX_BYTES)
        if data is None:
            raise HTTPException(status_code=502, detail="download failed or file too large")
        payload, size = data
        temp = target.with_suffix(".part")
        temp.write_bytes(payload)
        temp.replace(target)
        return {"url": public, "bytes": size, "cached": False}


def _cobalt_resolve(payload: dict) -> Optional[str]:
    request = urllib.request.Request(
        COBALT_URL + "/",
        data=json.dumps(payload).encode(),
        method="POST",
        headers={"accept": "application/json", "content-type": "application/json"},
    )
    try:
        with urllib.request.urlopen(request, timeout=60) as response:
            result = json.loads(response.read().decode())
    except Exception as error:  # noqa: BLE001 - surface as a soft failure
        log.warning("cobalt resolve failed: %s", error)
        return None
    if result.get("status") not in ("tunnel", "redirect"):
        log.info("cobalt status %s", result.get("status"))
        return None
    return result.get("url")


def _download_capped(url: str, limit: int):
    sink = bytearray()
    request = urllib.request.Request(url, headers={"user-agent": "Veil/1.0"})
    try:
        with urllib.request.urlopen(request, timeout=300) as response:
            while True:
                chunk = response.read(512 * 1024)
                if not chunk:
                    break
                sink.extend(chunk)
                if len(sink) > limit:
                    return None
    except Exception as error:  # noqa: BLE001
        log.warning("cobalt download failed: %s", error)
        return None
    # A tiny body is usually an error page, not a video.
    if len(sink) < 10_000 or not sink[4:8] == b"ftyp":
        return None
    return bytes(sink), len(sink)

@app.api_route("/cobalt/{path:path}", methods=["GET", "POST", "HEAD"])
async def cobalt_proxy(path: str, request: Request):
    # Cobalt resolves social links to a playable file. The gateway forwards the
    # tunnel stream so phones never need to reach this machine directly.
    # Only the API may ask for a resolve; the signed tunnel stream stays open
    # because the signed URL is what the player fetches.
    if request.method == "POST" and not path:
        require_origin(request)
    return await asyncio.to_thread(
        _cobalt_forward,
        path,
        request.url.query or "",
        request.method,
        dict(request.headers),
        await request.body() if request.method not in ("GET", "HEAD") else b"",
    )





@app.get("/health")
async def health():
    return {
        "ok": bool(bots),
        "bots": [{"id": b.bot_id, "username": b.username, "healthy": b.healthy} for b in bots],
        "cachedMetadata": len(meta_cache),
        "channel": getattr(bots[0].entity, "title", None) if bots else None,
    }


@app.post("/internal/upload")
async def upload(request: Request):
    require_origin(request)
    raw_length = request.headers.get("content-length")
    try:
        expected = int(raw_length) if raw_length else 0
    except ValueError:
        raise HTTPException(status_code=400, detail="bad content-length")
    if expected <= 0 or expected > MAX_UPLOAD:
        raise HTTPException(status_code=413, detail="upload too large")
    raw_filename = request.headers.get("x-veil-filename-b64", "")
    try:
        filename = base64.urlsafe_b64decode(raw_filename + "=" * (-len(raw_filename) % 4)).decode() or "file"
    except Exception:
        filename = "file"
    mime = request.headers.get("x-veil-mime", "application/octet-stream")
    attachment_id = request.headers.get("x-veil-attachment-id", "")

    tmp = tempfile.NamedTemporaryFile(prefix="veil-upload-", suffix=".bin", delete=False)
    tmp_path = tmp.name
    total = 0
    try:
        async for chunk in request.stream():
            total += len(chunk)
            if total > MAX_UPLOAD:
                raise HTTPException(status_code=413, detail="upload too large")
            await asyncio.to_thread(tmp.write, chunk)
        tmp.close()
        if total != expected:
            raise HTTPException(status_code=400, detail="incomplete upload")
        bot = choose_upload_bot()
        bot.active_uploads += 1
        try:
            caption = "Veil media" + ((" · " + attachment_id) if attachment_id else "")
            message_id = None
            if not BOT_API_DISABLED and total <= BOT_API_MAX:
                try:
                    message_id = await bot_api_upload(bot, tmp_path, filename, mime, caption)
                except Exception:
                    log.warning("bot api upload failed; retrying with mtproto", exc_info=True)
            if message_id is None:
                message = await bot.client.send_file(
                    bot.entity,
                    tmp_path,
                    caption=caption,
                    force_document=True,
                    mime_type=mime,
                    attributes=[DocumentAttributeFilename(filename)],
                    supports_streaming=mime.startswith("video/"),
                )
                message_id = int(message.id)
        finally:
            bot.active_uploads -= 1
        return {"botId": bot.bot_id, "messageId": message_id, "botUsername": bot.username}
    except HTTPException:
        raise
    except Exception as exc:
        log.exception("upload failed")
        raise HTTPException(status_code=502, detail="telegram upload failed: " + type(exc).__name__)
    finally:
        try:
            tmp.close()
        except Exception:
            pass
        try:
            os.unlink(tmp_path)
        except FileNotFoundError:
            pass


@app.api_route("/m/{attachment_id}", methods=["GET", "HEAD"])
async def media(attachment_id: str, request: Request):
    # The signed URL is the authorization for reads. Requiring the origin
    # shared secret here would break the direct stream host, where the client
    # cannot send a server-side header.
    if not UUID.match(attachment_id):
        raise HTTPException(status_code=404, detail="not found")
    query = dict(request.query_params)
    if not check_signed(attachment_id, query):
        raise HTTPException(status_code=403, detail="forbidden")
    match = KEY_RE.fullmatch(query.get("k", ""))
    if not match:
        raise HTTPException(status_code=404, detail="not found")
    bot_id, message_id = int(match.group(1)), int(match.group(2))
    bot = bots_by_id.get(bot_id)
    if not bot:
        raise HTTPException(status_code=404, detail="bot unavailable")
    meta = await resolve_meta(bot, message_id)
    selected = range_for(request.headers.get("range"), meta.size)
    start, end = selected if selected else (0, meta.size - 1)
    headers = response_headers(meta, start, end, selected is not None)
    if request.method == "HEAD":
        return Response(status_code=206 if selected else 200, headers=headers)
    return StreamingResponse(
        stream_range(bot, meta, start, end - start + 1),
        status_code=206 if selected else 200,
        headers=headers,
    )


@app.exception_handler(HTTPException)
async def http_error(request: Request, exc: HTTPException):
    headers = dict(exc.headers or {})
    headers.setdefault("cache-control", "no-store")
    return JSONResponse({"error": exc.detail}, status_code=exc.status_code, headers=headers)


def main() -> None:
    import uvicorn

    uvicorn.run(app, host=os.environ.get("TELEGRAM_GATEWAY_HOST", "127.0.0.1"), port=int(os.environ.get("TELEGRAM_GATEWAY_PORT", "8787")), log_level="info")


if __name__ == "__main__":
    main()