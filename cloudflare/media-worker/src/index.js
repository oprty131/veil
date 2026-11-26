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
  const target = originUrl(env, id, url.search);
  let lastError = null;
  // A gateway restart or a transient Telegram read error should not surface as
  // a 502 in the app. Retry once before giving up; 4xx responses are final.
  for (let attempt = 0; attempt < 2; attempt += 1) {
    try {
      // Do not use a fixed AbortSignal timeout here: it would also abort the
      // response body of a long video stream after that many seconds.
      const response = await fetch(target, { method: request.method, headers });
      if (response.status < 500 || attempt === 1) return response;
      try { await response.body?.cancel(); } catch { /* ignore */ }
    } catch (error) {
      lastError = error;
    }
    await new Promise((resolve) => setTimeout(resolve, 180));
  }
  if (lastError) throw lastError;
  throw new Error("Media origin unavailable");
}


const MAX_CACHE_BYTES = 50 * 1024 * 1024;
const warming = new Set();

function parseRange(value, total) {
  if (!value || total <= 0) return null;
  const match = /^bytes=(\d*)-(\d*)$/.exec(value.trim());
  if (!match) return null;
  let start;
  let end;
  if (match[1] === "") {
    const suffix = Number(match[2]);
    if (!Number.isFinite(suffix) || suffix <= 0) return { invalid: true };
    start = Math.max(0, total - suffix);
    end = total - 1;
  } else {
    start = Number(match[1]);
    end = match[2] === "" ? total - 1 : Number(match[2]);
  }
  if (!Number.isFinite(start) || !Number.isFinite(end)) return { invalid: true };
  if (start >= total || end < start) return { invalid: true };
  return { start, end: Math.min(end, total - 1) };
}

function totalFromContentRange(value) {
  const match = /\/(\d+)$/.exec(value || "");
  return match ? Number(match[1]) : 0;
}

function cacheRequest(id, key) {
  return new Request("https://media.peeky.cc/m/" + encodeURIComponent(id) + "?k=" + encodeURIComponent(key), { method: "GET" });
}

/** Slice a cached stream without buffering a whole video for every range. */
function sliceBody(body, start, end) {
  const reader = body.getReader();
  let offset = 0;
  return new ReadableStream({
    async pull(controller) {
      try {
        while (true) {
          const { done, value } = await reader.read();
          if (done) {
            controller.close();
            return;
          }
          const chunkStart = offset;
          offset += value.byteLength;
          if (offset <= start) continue;
          const from = Math.max(0, start - chunkStart);
          const to = Math.min(value.byteLength, end - chunkStart + 1);
          if (to > from) controller.enqueue(value.subarray(from, to));
          if (offset > end) {
            await reader.cancel();
            controller.close();
            return;
          }
          return;
        }
      } catch (error) {
        controller.error(error);
      }
    },
    cancel() {
      reader.cancel().catch(() => {});
    },
  });
}

async function cachedRange(hit, range) {
  if (hit.status !== 200) return null;
  const total = Number(hit.headers.get("content-length") || "0");
  if (total <= 0 || total > MAX_CACHE_BYTES) return null;
  const parsed = parseRange(range, total);
  if (!parsed) return null;
  if (parsed.invalid) {
    return new Response(null, {
      status: 416,
      headers: { "content-range": "bytes */" + total, "cache-control": "no-store" },
    });
  }
  const headers = new Headers(hit.headers);
  headers.set("content-range", "bytes " + parsed.start + "-" + parsed.end + "/" + total);
  headers.set("content-length", String(parsed.end - parsed.start + 1));
  headers.set("accept-ranges", "bytes");
  headers.set("cache-control", "public, max-age=604800, immutable");
  headers.set("x-veil-cache", "HIT-RANGE");
  return new Response(sliceBody(hit.body, parsed.start, parsed.end), { status: 206, headers });
}

async function warmVideo(request, url, env, id, cacheKey, signed) {
  if (warming.has(cacheKey.url)) return;
  warming.add(cacheKey.url);
  try {
    const fresh = await fetchOrigin({ method: "GET" }, url, env, id, null);
    if (!fresh.ok) return;
    const length = Number(fresh.headers.get("content-length") || "0");
    if (length <= 0 || length > MAX_CACHE_BYTES) return;
    const headers = responseHeaders(fresh, signed);
    headers.set("cache-control", "public, max-age=604800, immutable");
    await caches.default.put(cacheKey, new Response(fresh.body, { status: 200, headers }));
  } catch {
    // A failed warm is harmless; playback already has its range response.
  } finally {
    warming.delete(cacheKey.url);
  }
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
    const mediaType = signed.mime.startsWith("image/") || signed.mime.startsWith("audio/") || signed.mime.startsWith("video/");
    const cacheKey = request.method === "GET" && telegram && mediaType
      ? cacheRequest(id, signed.key)
      : null;

    if (cacheKey) {
      const hit = await caches.default.match(cacheKey);
      if (hit) {
        if (range) {
          const sliced = await cachedRange(hit, range);
          if (sliced) return sliced;
        } else {
          const headers = new Headers(hit.headers);
          headers.set("cache-control", "public, max-age=604800, immutable");
          headers.set("x-veil-cache", "HIT");
          return new Response(hit.body, { status: hit.status, headers });
        }
      }
    }

    let upstream;
    try {
      upstream = telegram
        ? await fetchOrigin(request, url, env, id, range)
        : await fetchB2(request, env, signed, range);
    } catch {
      return new Response("Media origin unavailable", { status: 502, headers: { "cache-control": "no-store", "retry-after": "2" } });
    }

    const headers = responseHeaders(upstream, signed);
    if (request.method === "HEAD") {
      headers.set("cache-control", "no-store");
      return new Response(null, { status: upstream.status, headers });
    }

    if (range) {
      headers.set("cache-control", "private, no-store");
      headers.set("x-veil-cache", "RANGE");
      // Range playback should start immediately. In parallel, warm the full
      // object only when it is small enough to serve later ranges from cache.
      const total = totalFromContentRange(upstream.headers.get("content-range"));
      if (cacheKey && upstream.ok && total > 0 && total <= MAX_CACHE_BYTES) {
        ctx.waitUntil(warmVideo(request, url, env, id, cacheKey, signed));
      }
      return new Response(upstream.body, { status: upstream.status, headers });
    }

    if (!upstream.ok) {
      headers.set("cache-control", "no-store");
      headers.set("x-veil-cache", "ERROR");
      return new Response(upstream.body, { status: upstream.status, headers });
    }

    headers.set("cache-control", "public, max-age=604800, immutable");
    const length = Number(upstream.headers.get("content-length") || "0");
    const stored = Boolean(cacheKey && length > 0 && length <= MAX_CACHE_BYTES);
    headers.set("x-veil-cache", stored ? "MISS" : "BYPASS");
    const response = new Response(upstream.body, { status: 200, headers });

    if (stored) {
      ctx.waitUntil(caches.default.put(cacheKey, response.clone()).catch(() => {}));
    }
    return response;
  },
};