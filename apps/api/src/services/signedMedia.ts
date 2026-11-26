import { createHmac } from "node:crypto";
import { config } from "../config.js";

export type SignableAttachment = {
  id: string;
  storageKey: string;
  mime: string;
  filename: string;
  kind?: "image" | "video" | "audio" | "file";
  bytes?: number;
};

// The Worker caches complete objects up to this size. Larger videos stream
// directly from the gateway so Cloudflare never has to hold or rewrite them.
const VIDEO_CACHE_MAX_BYTES = 50 * 1024 * 1024;

/**
 * Build a signed, expiring URL for the Cloudflare media Worker. The Worker
 * fetches the Oracle gateway directly, so the bytes never transit the API
 * origin. URLs are rounded to the hour so clients reloading a message get the
 * same URL and hit the same Cloudflare cache entry.
 */
export function signedMediaUrl(attachment: SignableAttachment, ttlSeconds = config.mediaPublic.urlTtlSec): string {
  const publicBase = config.mediaPublic.base.replace(/\/$/, "");
  const streamBase = config.mediaPublic.streamBase.replace(/\/$/, "");
  const telegramBacked = attachment.storageKey.startsWith("tg:");
  const cacheableVideo = !attachment.bytes || attachment.bytes <= VIDEO_CACHE_MAX_BYTES;
  const base = attachment.kind === "video" && telegramBacked && !cacheableVideo && streamBase
    ? streamBase
    : publicBase;
  const secret = config.mediaPublic.signingSecret || config.jwtSecret;
  if (!base || !secret) return "/v1/media/" + attachment.id;

  const exp = Math.floor(Date.now() / 3_600_000) * 3600 + Math.max(60, ttlSeconds);
  const payload = JSON.stringify([attachment.id, attachment.storageKey, attachment.mime, attachment.filename, exp]);
  const signature = createHmac("sha256", secret).update(payload).digest("base64url");

  const url = new URL(base + "/m/" + encodeURIComponent(attachment.id));
  url.searchParams.set("k", attachment.storageKey);
  url.searchParams.set("t", attachment.mime);
  url.searchParams.set("n", attachment.filename);
  url.searchParams.set("e", String(exp));
  url.searchParams.set("s", signature);
  return url.toString();
}
