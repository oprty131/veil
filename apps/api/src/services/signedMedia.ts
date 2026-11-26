import { createHmac } from "node:crypto";
import { config } from "../config.js";

export type SignableAttachment = {
  id: string;
  storageKey: string;
  mime: string;
  filename: string;
};

/**
 * Build a signed, expiring URL for the Cloudflare media Worker. The Worker
 * fetches B2 directly, so the bytes never transit the API origin. URLs are
 * rounded to the hour so clients reloading a message get the same URL and hit
 * the same Cloudflare cache entry.
 */
export function signedMediaUrl(attachment: SignableAttachment, ttlSeconds = config.mediaPublic.urlTtlSec): string {
  const base = config.mediaPublic.base.replace(/\/$/, "");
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
