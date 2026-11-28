import { execFile } from "node:child_process";
import { createHash, randomUUID } from "node:crypto";
import { promisify } from "node:util";
import { createReadStream, createWriteStream, existsSync, mkdirSync } from "node:fs";
import { readFile, rename, stat, unlink, writeFile } from "node:fs/promises";
import path from "node:path";
import { Transform } from "node:stream";
import { pipeline } from "node:stream/promises";
import type { MultipartFile } from "@fastify/multipart";
import { b2Enabled, config, telegramEnabled, telegramGatewayEnabled } from "../config.js";
import { one, q } from "../db/index.js";
import { badRequest, notFound, unavailable } from "../errors.js";
import { b2Delete, b2Put } from "../storage/b2.js";
import { sendDocument } from "./telegram.js";
import { uploadToTelegramGateway } from "./telegramGateway.js";

/** Telegram's Bot API refuses getFile above this size, so only mirror files it can return. */
const MAX_TELEGRAM_BYTES = 20 * 1024 * 1024;

const ALLOWED_KIND: Record<string, "image" | "video" | "audio" | "file"> = {
  "image/": "image",
  "video/": "video",
  "audio/": "audio",
};

const KIND_EXTENSIONS: Array<[RegExp, "image" | "video" | "audio"]> = [
  [/\.(png|jpe?g|gif|webp|heic|heif|avif|bmp|tiff?)$/i, "image"],
  [/\.(mp4|m4v|mov|webm|mkv|avi|3gp|ts)$/i, "video"],
  [/\.(m4a|mp3|ogg|oga|opus|wav|aac|flac|amr|weba|caf)$/i, "audio"],
];

function kindFor(mime: string, filename = ""): "image" | "video" | "audio" | "file" {
  for (const [prefix, kind] of Object.entries(ALLOWED_KIND)) if (mime.startsWith(prefix)) return kind;
  // Voice notes and phone exports sometimes arrive as octet-stream. The
  // extension is a better hint than treating them as opaque documents.
  for (const [pattern, kind] of KIND_EXTENSIONS) if (pattern.test(filename)) return kind;
  return "file";
}

/**
 * Store an already-downloaded file (social link media) the same way a chat
 * upload is stored: Telegram first, B2 second, local disk only when nothing
 * else is configured. The temporary file is removed afterwards.
 */
export async function storeLocalFile(
  filePath: string,
  filename: string,
  mime: string,
  uploaderId: string,
): Promise<UploadedAttachment> {
  const info = await stat(filePath);
  const bytes = Number(info.size);
  if (!bytes) throw badRequest("Empty media file");
  if (bytes > config.maxUploadBytes) throw badRequest("That video is too large to cache");
  const digest = await new Promise<string>((resolve, reject) => {
    const hash = createHash("sha256");
    createReadStream(filePath)
      .on("data", (chunk) => hash.update(chunk))
      .on("end", () => resolve(hash.digest("hex")))
      .on("error", reject);
  });
  const safe = safeName(filename);
  const meta = await probeMedia(filePath, kindFor(mime, safe));
  let storage = "local";
  let key = "embed/" + digest + (path.extname(safe) || ".mp4");

  if (telegramGatewayEnabled()) {
    const sent = await uploadToTelegramGateway({
      path: filePath,
      filename: safe,
      mime,
      bytes,
      attachmentId: digest.slice(0, 32),
    });
    storage = "telegram";
    key = "tg:" + sent.botId + ":" + sent.messageId;
  } else if (b2Enabled()) {
    await b2Put(key, createReadStream(filePath), mime, bytes);
    storage = "b2";
  } else {
    const absolute = storagePath(key);
    mkdirSync(path.dirname(absolute), { recursive: true });
    await rename(filePath, absolute);
    return {
      id: digest.slice(0, 32),
      kind: kindFor(mime, safe),
      filename: safe,
      mime,
      bytes,
      width: meta.width,
      height: meta.height,
      durationMs: meta.durationMs,
      url: "/v1/media/" + digest.slice(0, 32),
      sha256: digest,
    };
  }

  const row = await one<{ id: string }>(
    "insert into attachments (uploader_id, kind, filename, mime, bytes, width, height, duration_ms, storage, storage_key, sha256) " +
      "values ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11) returning id",
    [uploaderId, kindFor(mime, safe), safe, mime, bytes, meta.width, meta.height, meta.durationMs, storage, key, digest],
  );
  if (!row) throw new Error("failed to record cached media");
  return {
    id: row.id,
    kind: kindFor(mime, safe),
    filename: safe,
    mime,
    bytes,
    width: meta.width,
    height: meta.height,
    durationMs: meta.durationMs,
    url: "/v1/media/" + row.id,
    sha256: digest,
  };
}

const execFileAsync = promisify(execFile);

export type MediaMeta = { width: number | null; height: number | null; durationMs: number | null };

/**
 * Real media dimensions. Bubbles size themselves from these; without them every
 * photo was laid out as 16:9 and looked letterboxed or cropped.
 */
export async function probeMedia(file: string, kind: string): Promise<MediaMeta> {
  if (kind === "file") return { width: null, height: null, durationMs: null };
  try {
    const { stdout } = await execFileAsync(
      "ffprobe",
      ["-v", "error", "-select_streams", "v:0", "-show_entries", "stream=width,height:format=duration", "-of", "json", file],
      { timeout: 15_000, maxBuffer: 1024 * 1024 },
    );
    const data = JSON.parse(stdout) as {
      streams?: Array<{ width?: number; height?: number }>;
      format?: { duration?: string };
    };
    const stream = data.streams?.[0] ?? {};
    const seconds = Number(data.format?.duration);
    return {
      width: Number(stream.width) || null,
      height: Number(stream.height) || null,
      durationMs: Number.isFinite(seconds) ? Math.round(seconds * 1000) : null,
    };
  } catch {
    return { width: null, height: null, durationMs: null };
  }
}

export function storagePath(key: string): string {
  const resolved = path.resolve(config.mediaDir, key);
  if (!resolved.startsWith(path.resolve(config.mediaDir) + path.sep)) throw badRequest("Invalid storage key");
  return resolved;
}

function safeName(name: string): string {
  return name.replace(/[^a-zA-Z0-9._-]/g, "_").slice(-120) || "file";
}

export type UploadedAttachment = {
  id: string;
  kind: "image" | "video" | "audio" | "file";
  filename: string;
  mime: string;
  bytes: number;
  width: number | null;
  height: number | null;
  durationMs: number | null;
  url: string;
  sha256: string;
};

export async function storeUpload(
  part: MultipartFile,
  uploaderId: string,
  options: { keepLocal?: boolean } = {},
): Promise<UploadedAttachment> {
  const mime = (part.mimetype || "application/octet-stream").toLowerCase();
  if (mime.startsWith("video/") || mime.startsWith("image/")) {
    if (!/^[a-z0-9.+-]+\/[a-z0-9.+-]+$/.test(mime)) throw badRequest("Unsupported mime type");
  }
  const now = new Date();
  const dir = path.join(String(now.getUTCFullYear()), String(now.getUTCMonth() + 1).padStart(2, "0"));
  const filename = safeName(part.filename || "upload.bin");
  const ext = path.extname(filename).slice(0, 12);
  let key = path.posix.join(dir, randomUUID() + ext);
  const absolute = storagePath(key);
  mkdirSync(path.dirname(absolute), { recursive: true });

  const hash = createHash("sha256");
  const hasher = new Transform({
    transform(chunk: Buffer, _encoding, callback) {
      hash.update(chunk);
      callback(null, chunk);
    },
  });
  try {
    // Hash while the upload is being written. Re-reading a multi-GB video just
    // to compute its digest added a pointless full-disk pass before Telegram.
    await pipeline(part.file, hasher, createWriteStream(absolute));
  } catch (err) {
    await unlink(absolute).catch(() => undefined);
    throw err;
  }
  const written = await stat(absolute);
  if (written.size > config.maxUploadBytes) {
    await unlink(absolute).catch(() => undefined);
    throw badRequest("Upload exceeds " + config.maxUploadBytes + " bytes");
  }
  if (written.size === 0) {
    await unlink(absolute).catch(() => undefined);
    throw badRequest("Empty upload");
  }
  const bytes = written.size;
  const digest = hash.digest("hex");
  const meta = await probeMedia(absolute, kindFor(mime, filename));

  let storage = "local";
  if (telegramGatewayEnabled()) {
    try {
      const sent = await uploadToTelegramGateway({
        path: absolute,
        filename,
        mime,
        bytes,
        attachmentId: path.basename(key, ext),
      });
      storage = "telegram";
      key = "tg:" + sent.botId + ":" + sent.messageId;
      // Telegram is the only durable copy. Never keep an Oracle-side media
      // cache: the gateway streams directly from the channel on read.
      await unlink(absolute).catch(() => undefined);
    } catch (err) {
      console.error("[media] Telegram gateway upload failed; rejecting upload", err);
      await unlink(absolute).catch(() => undefined);
      throw unavailable("Media storage is temporarily unavailable");
    }
  } else if (b2Enabled()) {
    try {
      await b2Put(key, createReadStream(absolute), mime, bytes);
      storage = "b2";
      // B2 remains the durable source of truth. Avatars and other hot media can
      // keep the local upload as a read-through cache so image rendering does
      // not spend a B2 Class B transaction on every view (and keeps working
      // when the account's daily download cap is reached).
      if (!options.keepLocal) await unlink(absolute).catch(() => undefined);
    } catch (err) {
      // With B2 configured, media is B2-only. Never silently fall back to the
      // application disk: fail the upload and let the client retry instead.
      console.error("[media] B2 upload failed; rejecting upload", err);
      await unlink(absolute).catch(() => undefined);
      await b2Delete(key).catch(() => undefined);
      throw unavailable("Media storage is temporarily unavailable");
    }
  }

  let row;
  try {
    row = await one<{
      id: string;
      kind: "image" | "video" | "audio" | "file";
      filename: string;
      mime: string;
      bytes: string;
      sha256: string;
    }>(
      "insert into attachments (uploader_id, kind, filename, mime, bytes, width, height, duration_ms, storage, storage_key, sha256) " +
        "values ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11) returning id, kind, filename, mime, bytes, sha256",
      [uploaderId, kindFor(mime, filename), filename, mime, bytes, meta.width, meta.height, meta.durationMs, storage, key, digest],
    );
  } catch (err) {
    if (storage === "b2") await b2Delete(key).catch(() => undefined);
    throw err;
  }
  if (!row) throw new Error("failed to record attachment");
  return {
    id: row.id,
    kind: row.kind,
    filename: row.filename,
    mime: row.mime,
    bytes: Number(row.bytes),
    width: meta.width,
    height: meta.height,
    durationMs: meta.durationMs,
    url: "/v1/media/" + row.id,
    sha256: row.sha256,
  };
}

export type DownloadAttachment = {
  id: string;
  message_id: string | null;
  uploader_id: string | null;
  kind: "image" | "video" | "audio" | "file";
  storage: string;
  storage_key: string;
  bytes: string;
  mime: string;
  filename: string;
  telegram_file_id: string | null;
};

export async function attachmentForDownload(attachmentId: string): Promise<DownloadAttachment> {
  const row = await one<DownloadAttachment>(
    "select id, message_id, uploader_id, kind, storage, storage_key, bytes, mime, filename, telegram_file_id " +
      "from attachments where id = $1",
    [attachmentId],
  );
  if (!row) throw notFound("Attachment not found");
  return row;
}

export function localFileExists(key: string): boolean {
  return existsSync(storagePath(key));
}

export async function attachmentPath(key: string): Promise<{ path: string; size: number } | null> {
  try {
    const p = storagePath(key);
    const s = await stat(p);
    return { path: p, size: s.size };
  } catch {
    return null;
  }
}

/**
 * Copy an uploaded image/video/audio into the Telegram archive channel.
 * The local file stays in place unless TELEGRAM_MEDIA_STORE is enabled.
 */
export async function mirrorAttachmentToTelegram(attachmentId: string): Promise<boolean> {
  if (!telegramEnabled() || !config.telegram.mediaOffload) return false;
  const row = await one<{
    id: string;
    kind: string;
    storage: string;
    storage_key: string;
    filename: string;
    mime: string;
    bytes: string;
    telegram_file_id: string | null;
  }>(
    "select id, kind, storage, storage_key, filename, mime, bytes, telegram_file_id from attachments where id = $1",
    [attachmentId],
  );
  if (!row || row.telegram_file_id) return false;
  if (!["image", "video", "audio"].includes(row.kind)) return false;
  if (Number(row.bytes) > MAX_TELEGRAM_BYTES) return false;
  // Telegram mirroring is a legacy local-storage path. B2 is already the cold
  // archive, and downloading it back just to upload it to Telegram would double
  // the bandwidth for no benefit.
  if (row.storage !== "local") return false;
  const local = await attachmentPath(row.storage_key);
  if (!local) return false;

  const bytes = await readFile(local.path);
  const sent = await sendDocument({
    filename: row.filename,
    bytes,
    mime: row.mime,
    caption: "Veil media · " + row.id,
  });
  await q("update attachments set telegram_file_id = $1 where id = $2", [sent.fileId, row.id]);
  if (config.telegram.mediaStore) await unlink(local.path).catch(() => undefined);
  return true;
}

/** Cache a Telegram download so repeated views do not hit the Bot API. */
export async function cacheTelegramMedia(storageKey: string, bytes: Buffer): Promise<void> {
  const absolute = storagePath(storageKey);
  mkdirSync(path.dirname(absolute), { recursive: true });
  const tmp = absolute + ".part";
  await writeFile(tmp, bytes);
  await rename(tmp, absolute);
}

export { createReadStream };
