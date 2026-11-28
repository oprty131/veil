import { createHash } from "node:crypto";
import { createWriteStream } from "node:fs";
import { open, unlink } from "node:fs/promises";
import path from "node:path";
import { Readable } from "node:stream";
import { pipeline } from "node:stream/promises";
import type { FastifyInstance } from "fastify";
import { z } from "zod";
import type { Cache } from "../cache.js";
import { config } from "../config.js";
import { one } from "../db/index.js";
import { badRequest, parse } from "../errors.js";
import { makeAuthenticate } from "../http/auth.js";
import { storeLocalFile } from "../services/media.js";
import { signedMediaUrl } from "../services/signedMedia.js";

/**
 * Social links are resolved by a self-hosted cobalt instance. The clip is
 * downloaded once and stored like chat media (Telegram first, B2 second), then
 * served with byte ranges. Cobalt's own tunnel is a one-shot stream without
 * range support, which players refuse to seek or sometimes to open at all.
 */
const EMBED_HOSTS = [
  "youtube.com",
  "youtu.be",
  "m.youtube.com",
  "music.youtube.com",
  "tiktok.com",
  "vm.tiktok.com",
  "vt.tiktok.com",
  "instagram.com",
  "twitter.com",
  "x.com",
  "reddit.com",
  "redd.it",
  "facebook.com",
  "fb.watch",
  "vimeo.com",
  "dailymotion.com",
  "dai.ly",
  "twitch.tv",
  "clips.twitch.tv",
  "soundcloud.com",
  "pinterest.com",
  "bilibili.com",
  "snapchat.com",
  "tumblr.com",
  "ok.ru",
  "rutube.ru",
  "streamable.com",
  "loom.com",
  "bsky.app",
];

const NEGATIVE_TTL_SECONDS = 5 * 60;
const MEDIA_TTL_SECONDS = 24 * 60 * 60;
const MAX_EMBED_BYTES = 300 * 1024 * 1024;

function supported(host: string): boolean {
  const clean = host.toLowerCase().replace(/^www\./, "");
  return EMBED_HOSTS.some((entry) => clean === entry || clean.endsWith("." + entry));
}

/** Cobalt on the Oracle host returns its own loopback tunnel URLs. */
function publicUrl(url: string): string {
  const base = config.cobalt.publicBase.replace(/\/$/, "");
  return url.replace(/^https?:\/\/(127\.0\.0\.1|localhost|\[::1\]):9000/, base);
}

type Cobalt = {
  status?: string;
  url?: string;
  filename?: string;
  error?: { code?: string };
};

export function registerEmbedRoutes(app: FastifyInstance, deps: { cache: Cache }): void {
  const authenticate = makeAuthenticate({ cache: deps.cache });

  app.post("/v1/embed/resolve", { preHandler: authenticate }, async (req) => {
    const input = parse(z.object({ url: z.string().url().max(2000) }), req.body);
    const userId = req.auth!.sub;
    let host = "";
    try {
      host = new URL(input.url).hostname;
    } catch {
      throw badRequest("That link could not be read");
    }
    if (!supported(host)) return { status: "unsupported" as const };

    const key = "embed:v3:" + createHash("sha256").update(input.url).digest("hex");
    const cached = await deps.cache.get<{ id?: string }>(key).catch(() => null);
    if (cached?.id) {
      const signed = await signAttachment(cached.id);
      if (signed) return { status: "ok" as const, kind: "video" as const, url: signed.url, bytes: signed.bytes };
    }

    let payload: Cobalt;
    try {
      const response = await fetch(config.cobalt.url, {
        method: "POST",
        headers: {
          accept: "application/json",
          "content-type": "application/json",
          "x-veil-origin-secret": config.telegramGateway.secret,
        },
        body: JSON.stringify({
          url: input.url,
          videoQuality: "1080",
          youtubeVideoCodec: "h264",
          youtubeDubLang: "en",
          disableMetadata: true,
        }),
        signal: AbortSignal.timeout(45_000),
      });
      if (!response.ok) return { status: "error" as const, code: "http_" + response.status };
      payload = (await response.json()) as Cobalt;
    } catch {
      return { status: "error" as const, code: "unreachable" };
    }

    if ((payload.status === "tunnel" || payload.status === "redirect") && payload.url) {
      const stored = await fetchAndStore(publicUrl(payload.url), payload.filename, userId);
      if (!stored) return { status: "error" as const, code: "download" };
      await deps.cache.set(key, { id: stored.id }, MEDIA_TTL_SECONDS).catch(() => undefined);
      return { status: "ok" as const, kind: "video" as const, url: stored.url, bytes: stored.bytes };
    }

    const failure = {
      status: "error" as const,
      code: payload.error?.code ?? payload.status ?? "unknown",
    };
    await deps.cache.set(key, failure, NEGATIVE_TTL_SECONDS).catch(() => undefined);
    return failure;
  });
}

async function signAttachment(id: string): Promise<{ url: string; bytes: number } | null> {
  const row = await one<{
    id: string;
    storage_key: string;
    mime: string;
    filename: string;
    kind: "image" | "video" | "audio" | "file";
    bytes: string;
  }>("select id, storage_key, mime, filename, kind, bytes from attachments where id = $1", [id]);
  if (!row) return null;
  return {
    url: signedMediaUrl({
      id: row.id,
      storageKey: row.storage_key,
      mime: row.mime,
      filename: row.filename,
      kind: row.kind,
      bytes: Number(row.bytes),
    }),
    bytes: Number(row.bytes),
  };
}

async function fetchAndStore(
  mediaUrl: string,
  filename: string | undefined,
  userId: string,
): Promise<{ id: string; url: string; bytes: number } | null> {
  const target = path.join(
    config.mediaDir,
    ".embed-" + createHash("sha256").update(mediaUrl).digest("hex") + ".mp4",
  );
  try {
    const response = await fetch(mediaUrl, { signal: AbortSignal.timeout(240_000) });
    if (!response.ok || !response.body) return null;
    const declared = Number(response.headers.get("content-length") ?? 0);
    if (declared > MAX_EMBED_BYTES) return null;
    await pipeline(Readable.fromWeb(response.body as any), createWriteStream(target));

    const handle = await open(target, "r");
    try {
      const header = Buffer.alloc(12);
      await handle.read(header, 0, 12, 0);
      const size = (await handle.stat()).size;
      // Reject error pages and truncated streams before storing anything.
      if (size < 10_000 || size > MAX_EMBED_BYTES || header.subarray(4, 8).toString() !== "ftyp") {
        return null;
      }
    } finally {
      await handle.close();
    }

    const stored = await storeLocalFile(target, filename || "video.mp4", "video/mp4", userId);
    const signed = await signAttachment(stored.id);
    if (!signed) return null;
    return { id: stored.id, url: signed.url, bytes: stored.bytes };
  } catch {
    return null;
  } finally {
    await unlink(target).catch(() => undefined);
  }
}
