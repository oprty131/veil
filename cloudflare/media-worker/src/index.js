import { AwsClient } from "aws4fetch";

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const TELEGRAM_KEY = /^tg:-?\d+:\d+$/;
const encoder = new TextEncoder();

let cachedHmacKey = null;
let cachedHmacSecret = "";

function base64url(bytes) {
  let binary = "";
  for (const byte of bytes) binary += String.fromCharCode(byte);
  return btoa(binary).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

function equal(a, b) {
  if (a.length !== b.length) return false;
  let diff = 0;
  for (let i = 0; i < a.length; i += 1) diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return diff === 0;
}

async function hmacKey(secret) {
  if (cachedHmacKey && cachedHmacSecret === secret) return cachedHmacKey;
  cachedHmacKey = await crypto.subtle.importKey(
    "raw",
    encoder.encode(secret),
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["sign"],
  );
  cachedHmacSecret = secret;
  return cachedHmacKey;
}

async function verify(url, id, env) {
  const key = url.searchParams.get("k") || "";
  const mime = url.searchParams.get("t") || "application/octet-stream";
  const filename = url.searchParams.get("n") || "file";
  const exp = Number(url.searchParams.get("e"));
  const signature = url.searchParams.get("s") || "";
  if (!key || key.startsWith("/") || key.includes("..") || key.length > 1024) return null;
  if (!Number.isFinite(exp) || exp < Math.floor(Date.now() / 1000)) return null;
  const payload = JSON.stringify([id, key, mime, filename, exp]);
  const keyHandle = await hmacKey(env.MEDIA_SIGNING_SECRET);
  const expected = base64url(new Uint8Array(await crypto.subtle.sign("HMAC", keyHandle, encoder.encode(payload))));
  return equal(expected, signature) ? { key, mime, filename, exp } : null;
}

function b2Url(env, key) {
  const prefix = (env.B2_PREFIX || "").replace(/^\/+|\/+$/g, "");
  const objectKey = prefix ? prefix + "/" + key.replace(/^\/+/, "") : key.replace(/^\/+/, "");
  const encodedKey = objectKey.split("/").map(encodeURIComponent).join("/");
  return env.B2_ENDPOINT.replace(/\/+$/, "") + "/" + encodeURIComponent(env.B2_BUCKET) + "/" + encodedKey;
}

function originUrl(env, id, search) {
  const base = (env.ORIGIN_BASE || "https://media-origin.peeky.cc").replace(/\/+$/, "");
  const target = new URL(base + "/m/" + encodeURIComponent(id));
  target.search = search || "";
  return target;
}

function responseHeaders(upstream, signed) {
  const headers = new Headers();
  for (const name of ["content-type", "content-length", "content-range", "accept-ranges", "etag", "last-modified"]) {
    const value = upstream.headers.get(name);
    if (value) headers.set(name, value);
  }
  if (!headers.has("content-type")) headers.set("content-type", signed.mime);
  if (!headers.has("accept-ranges")) headers.set("accept-ranges", "bytes");
  const safeName = signed.filename.replace(/[\r\n"\\]/g, "_").slice(-180) || "file";
  headers.set("content-disposition", "inline; filename=\"" + safeName + "\"");
  return headers;
}

async function fetchOrigin(request, url, env, id, range) {
  if (!env.ORIGIN_SECRET) throw new Error("ORIGIN_SECRET is not configured");
  const headers = new Headers();
  headers.set("x-veil-origin-secret", env.ORIGIN_SECRET);
  if (range) headers.set("range", range);
  return fetch(originUrl(env, id, url.search), { method: request.method, headers });
}

async function fetchB2(request, env, signed, range) {
  const aws = new AwsClient({
    accessKeyId: env.B2_KEY_ID,
    secretAccessKey: env.B2_APPLICATION_KEY,
    service: "s3",
    region: env.B2_REGION || "us-west-004",
  });
  const headers = {};
  if (range) headers.range = range;
  return aws.fetch(b2Url(env, signed.key), { method: request.method, headers });
}

export default {
  async fetch(request, env, ctx) {
    const url = new URL(request.url);
    const match = url.pathname.match(/^\/m\/([^/]+)$/);
    if (!match) return new Response("Not found", { status: 404 });

    const id = decodeURIComponent(match[1]);
    if (!UUID.test(id)) return new Response("Not found", { status: 404 });
    if (request.method !== "GET" && request.method !== "HEAD") {
      return new Response("Method not allowed", { status: 405, headers: { allow: "GET, HEAD" } });
    }

    const signed = await verify(url, id, env);
    if (!signed) return new Response("Forbidden", { status: 403, headers: { "cache-control": "no-store" } });

    const range = request.headers.get("range");
    const telegram = TELEGRAM_KEY.test(signed.key);
    const mediaType = signed.mime.startsWith("image/") || signed.mime.startsWith("audio/");
    const cacheable = request.method === "GET" && !range && telegram && mediaType;
    const cacheKey = cacheable
      ? new Request("https://media.peeky.cc/m/" + encodeURIComponent(id) + "?k=" + encodeURIComponent(signed.key), { method: "GET" })
      : null;

    if (cacheKey) {
      const cache = caches.default;
      const hit = await cache.match(cacheKey);
      if (hit) {
        const headers = new Headers(hit.headers);
        headers.set("cache-control", "public, max-age=604800, immutable");
        headers.set("x-veil-cache", "HIT");
        return new Response(hit.body, { status: hit.status, headers });
      }
    }

    let upstream;
    try {
      upstream = telegram
        ? await fetchOrigin(request, url, env, id, range)
        : await fetchB2(request, env, signed, range);
    } catch {
      return new Response("Media origin unavailable", { status: 502, headers: { "cache-control": "no-store" } });
    }

    const headers = responseHeaders(upstream, signed);
    if (request.method === "HEAD") {
      headers.set("cache-control", "no-store");
      return new Response(null, { status: upstream.status, headers });
    }

    if (range) {
      headers.set("cache-control", "private, no-store");
      headers.set("x-veil-cache", "RANGE");
      return new Response(upstream.body, { status: upstream.status, headers });
    }

    if (!upstream.ok) {
      headers.set("cache-control", "no-store");
      headers.set("x-veil-cache", "ERROR");
      return new Response(upstream.body, { status: upstream.status, headers });
    }

    headers.set("cache-control", "public, max-age=604800, immutable");
    headers.set("x-veil-cache", cacheKey ? "MISS" : "BYPASS");
    const response = new Response(upstream.body, { status: 200, headers });

    if (cacheKey) {
      const length = Number(upstream.headers.get("content-length") || "0");
      if (length > 0 && length <= 25 * 1024 * 1024) {
        ctx.waitUntil(caches.default.put(cacheKey, response.clone()).catch(() => {}));
      }
    }
    return response;
  },
};