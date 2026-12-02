import { createHmac, timingSafeEqual } from "node:crypto";
import { config } from "../config.js";

export type SignableAttachment = {
  id: string;
  storageKey: string;
  mime: string;
  filename: string;
  kind?: "image" | "video" | "audio" | "file";
  bytes?: number;
};

/**
 * Build a signed, expiring URL for the Cloudflare media Worker. The Worker
 * serves Telegram-gateway and B2 objects and caches the full file at the edge,
 * so repeat views, seeks and other users in the same colo never touch the VPS.
 * URLs are rounded to a stable bucket so clients reloading a message get the
 * same URL and hit the same cache entry.
 */
export function signedMediaUrl(attachment: SignableAttachment, ttlSeconds = config.mediaPublic.urlTtlSec): string {
  const publicBase = config.mediaPublic.base.replace(/\/$/, "");
  const streamBase = config.mediaPublic.streamBase.replace(/\/$/, "");
  // Route every media type through the Worker. It now proxies ranges from the
  // fast local gateway and can cache objects up to 512 MB; the old
  // stream.peeky.cc split sent large videos through the slow Oracle gateway.
  const base = publicBase || streamBase;
  const secret = config.mediaPublic.signingSecret || config.jwtSecret;
  if (!base || !secret) return "/v1/media/" + attachment.id;

  // Round the expiry to a stable bucket so the *same* attachment keeps the same
  // signed URL for hours instead of changing every hour. Stable URLs are what
  // make the Cloudflare edge cache actually hit on repeat views.
  const bucket = Math.min(Math.max(ttlSeconds, 3600), 86_400);
  const exp = Math.floor(Date.now() / 1000 / bucket) * bucket + Math.max(60, ttlSeconds);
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

/**
 * Verify a signed read URL. The Telegram gateway and the media Worker both use
 * this same query signature; the API uses it for its local read proxy.
 */
export function verifySignedMediaUrl(
  id: string,
  query: URLSearchParams,
): { storageKey: string; mime: string; filename: string; expires: number } | null {
  const key = query.get("k") ?? "";
  const mime = query.get("t") ?? "";
  const filename = query.get("n") ?? "";
  const rawExp = query.get("e") ?? "";
  const signature = query.get("s") ?? "";
  if (!key || !mime || !filename || !rawExp || !signature) return null;
  if (key.startsWith("/") || key.includes("..") || key.length > 1024) return null;
  const expires = Number(rawExp);
  if (!Number.isFinite(expires) || expires < Math.floor(Date.now() / 1000)) return null;
  const secret = config.mediaPublic.signingSecret || config.jwtSecret;
  if (!secret) return null;
  const payload = JSON.stringify([id, key, mime, filename, expires]);
  const expected = createHmac("sha256", secret).update(payload).digest("base64url");
  const a = Buffer.from(expected);
  const b = Buffer.from(signature);
  if (a.length !== b.length || !timingSafeEqual(a, b)) return null;
  return { storageKey: key, mime, filename, expires };
}
