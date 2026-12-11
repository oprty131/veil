import { AwsClient } from "aws4fetch";

const DEFAULT_MAX_CACHE_BYTES = 512 * 1024 * 1024;

function maxCacheBytes(env) {
  const value = Number(env.MEDIA_CACHE_MAX_BYTES);
  return Number.isFinite(value) && value > 0 ? value : DEFAULT_MAX_CACHE_BYTES;
}

function json(status, body) {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      "content-type": "application/json; charset=utf-8",
      "cache-control": "no-store",
    },
  });
}

function timingSafeEqual(a, b) {
  if (a.length !== b.length) return false;
  let out = 0;
  for (let i = 0; i < a.length; i += 1) out |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return out === 0;
}

function toHex(bytes) {
  let out = "";
  for (const b of bytes) out += b.toString(16).padStart(2, "0");
  return out;
}

async function hmacHex(secret, message) {
  const key = await crypto.subtle.importKey(
    "raw",
    new TextEncoder().encode(secret),
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const sig = await crypto.subtle.sign("HMAC", key, new TextEncoder().encode(message));
  return toHex(new Uint8Array(sig));
}

function toBase64Url(bytes) {
  let bin = "";
  for (let i = 0; i < bytes.length; i += 1) bin += String.fromCharCode(bytes[i]);
  return btoa(bin).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/g, "");
}

async function hmacBase64Url(secret, value) {
  const cryptoKey = await crypto.subtle.importKey("raw", new TextEncoder().encode(secret), { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
  const sig = await crypto.subtle.sign("HMAC", cryptoKey, new TextEncoder().encode(value));
  return toBase64Url(new Uint8Array(sig));
}

async function verify(request, env, id) {
  const url = new URL(request.url);
  const k = url.searchParams.get("k") ?? "";
  const t = url.searchParams.get("t") ?? "";
  const n = url.searchParams.get("n") ?? "";
  const e = Number(url.searchParams.get("e") || "0");
  const sParam = url.searchParams.get("s") || "";
  if (!url.searchParams.has("k") || !url.searchParams.has("t") || !url.searchParams.has("n") || !sParam) return null;
  if (!Number.isFinite(e) || e <= Math.floor(Date.now() / 1000)) return null;
  // Accept both names: the API and docs use MEDIA_SIGNING_SECRET, while an
  // earlier Worker revision was deployed with MEDIA_PUBLIC_SIGNING_SECRET.
  const secret = String(env.MEDIA_SIGNING_SECRET || env.MEDIA_PUBLIC_SIGNING_SECRET || "");
  if (!secret) return null;
  const payload = JSON.stringify([id, k, t, n, e]);
  const expected = await hmacBase64Url(secret, payload);
  if (!timingSafeEqual(expected, sParam)) return null;
  const storage = k.startsWith("tg:") ? "telegram" : "unknown";
  return { exp: e, storage, key: k, mime: t, filename: n, signed: url.search };
}

function originBase(env) {
  const base = String(env.GATEWAY_BASE || env.ORIGIN_BASE || "").replace(/\/+$/, "");
  if (!base) throw new Error("gateway base not configured");
  return base;
}

function b2Url(env, key) {
  const prefix = String(env.B2_PREFIX || "").replace(/^\/+|\/+$/g, "");
  const objectKey = prefix ? prefix + "/" + key.replace(/^\/+/, "") : key.replace(/^\/+/, "");
  const encodedKey = objectKey.split("/").map(encodeURIComponent).join("/");
  return String(env.B2_ENDPOINT || "").replace(/\/+$/, "") + "/" + encodeURIComponent(env.B2_BUCKET) + "/" + encodedKey;
}

async function fetchB2(request, env, key, range) {
  const aws = new AwsClient({
    accessKeyId: env.B2_KEY_ID,
    secretAccessKey: env.B2_APPLICATION_KEY,
    service: "s3",
    region: env.B2_REGION || "us-west-004",
  });
  const headers = {};
  if (range) headers.range = range;
  return aws.fetch(b2Url(env, key), { method: request.method, headers });
}

function cacheRequest(id, verified) {
  // Stable cache key: ignore exp/sig/disposition so refreshed signed URLs hit edge cache.
  const stable = new URLSearchParams();
  stable.set("storage", verified.storage);
  stable.set("key", verified.key);
  return new Request("https://cache.veil.media/m/" + encodeURIComponent(id) + "?" + stable.toString());
}

function mediaKind(contentType) {
  const type = String(contentType || "").toLowerCase();
  if (type.startsWith("image/")) return "image";
  if (type.startsWith("audio/")) return "audio";
  if (type.startsWith("video/")) return "video";
  if (type === "application/pdf") return "document";
  return "other";
}

function parseRange(header, total) {
  const m = /^bytes=(\d*)-(\d*)$/i.exec(String(header || "").trim());
  if (!m) return null;
  if (m[1] === "" && m[2] === "") return null;
  let start;
  let end;
  if (m[1] === "") {
    const suffix = Number(m[2]);
    if (!Number.isFinite(suffix) || suffix <= 0) return null;
    start = Math.max(total - suffix, 0);
    end = total - 1;
  } else {
    start = Number(m[1]);
    end = m[2] === "" ? total - 1 : Number(m[2]);
  }
  if (!Number.isFinite(start) || !Number.isFinite(end) || start < 0 || end < start || start >= total) {
    return null;
  }
  end = Math.min(end, total - 1);
  return { start, end, length: end - start + 1 };
}

function sliceBody(body, start, length) {
  if (!body) return body;
  let offset = 0;
  let remaining = length;
  return body.pipeThrough(
    new TransformStream({
      transform(chunk, controller) {
        if (remaining <= 0) return;
        const bytes = chunk instanceof Uint8Array ? chunk : new Uint8Array(chunk);
        const chunkStart = offset;
        const chunkEnd = offset + bytes.byteLength;
        offset = chunkEnd;
        if (chunkEnd <= start) return;
        const from = Math.max(start - chunkStart, 0);
        const to = Math.min(from + remaining, bytes.byteLength);
        if (to > from) {
          controller.enqueue(bytes.subarray(from, to));
          remaining -= to - from;
        }
      },
    }),
  );
}

function totalFromContentRange(value) {
  const m = /\/(\d+)\s*$/.exec(String(value || ""));
  if (!m) return 0;
  const total = Number(m[1]);
  return Number.isFinite(total) && total > 0 ? total : 0;
}

function passthroughHeaders(upstream, cacheState) {
  const headers = new Headers(upstream.headers);
  headers.set("x-veil-cache", cacheState || "BYPASS");
  return new Response(upstream.body, { status: upstream.status, headers });
}

function responseHeaders(upstream, cacheState) {
  const headers = new Headers();
  const contentType = upstream.headers.get("content-type");
  const contentLength = upstream.headers.get("content-length");
  const disposition = upstream.headers.get("content-disposition");
  const etag = upstream.headers.get("etag");
  const lastModified = upstream.headers.get("last-modified");
  if (contentType) headers.set("content-type", contentType);
  if (contentLength) headers.set("content-length", contentLength);
  if (disposition) headers.set("content-disposition", disposition);
  if (etag) headers.set("etag", etag);
  if (lastModified) headers.set("last-modified", lastModified);
  headers.set("accept-ranges", "bytes");
  headers.set("cache-control", "public, max-age=604800, immutable");
  headers.set("x-content-type-options", "nosniff");
  headers.set("x-veil-cache", cacheState);
  return headers;
}

async function fetchOrigin(request, url, env, id, range) {
  const headers = new Headers();
  if (range) headers.set("range", range);
  const target = originBase(env) + "/m/" + encodeURIComponent(id) + url.search;
  const init = { method: request.method, headers };
  for (let attempt = 0; attempt < 2; attempt += 1) {
    try {
      const upstream = await fetch(target, init);
      if (upstream.status >= 500 && upstream.status < 600 && attempt === 0) continue;
      return upstream;
    } catch (error) {
      if (attempt === 0) continue;
      throw error;
    }
  }
  return fetch(target, init);
}

async function warmFullCache(cacheKey, fetchUpstream) {
  const fresh = await fetchUpstream({ method: "GET" });
  if (!fresh.ok || fresh.status !== 200) return;
  const headers = responseHeaders(fresh, "MISS");
  const len = fresh.headers.get("content-length");
  if (len) headers.set("content-length", len);
  await caches.default.put(cacheKey, new Response(fresh.body, { status: 200, headers }));
}

async function handleM(request, env, ctx) {
  if (request.method !== "GET" && request.method !== "HEAD") {
    return json(405, { ok: false, error: "method not allowed" });
  }

  const url = new URL(request.url);
  const id = url.pathname.split("/").pop() || "";
  if (!id) return json(400, { ok: false, error: "missing id" });

  const verified = await verify(request, env, id);
  if (!verified) return json(403, { ok: false, error: "invalid or expired signature" });

  const isTelegram = verified.storage === "telegram";
  const limit = maxCacheBytes(env);
  const range = request.headers.get("range");
  // Cache both Telegram-backed objects and legacy B2 objects. The cache key
  // uses the immutable storage key, not the rotating signature, so refreshed
  // signed URLs still hit the same Cloudflare entry.
  const cacheKey = cacheRequest(id, verified);
  // Telegram-backed objects come from the gateway; legacy rows still live in
  // B2 and are signed with their original storage key.
  const fetchUpstream = (req, rng) =>
    isTelegram ? fetchOrigin(req, url, env, id, rng) : fetchB2(req, env, verified.key, rng);
  const warm = () => warmFullCache(cacheKey, (req) => fetchUpstream(req, null));

  // Edge cache hit: serve full object or slice range from cached 200.
  if (cacheKey && request.method === "GET") {
    const cached = await caches.default.match(cacheKey);
    if (cached) {
      const total = Number(cached.headers.get("content-length") || 0);
      if (range && total > 0) {
        const parsed = parseRange(range, total);
        if (!parsed) {
          return new Response(null, {
            status: 416,
            headers: {
              "content-range": "bytes */" + total,
              "accept-ranges": "bytes",
              "cache-control": "public, max-age=604800, immutable",
              "x-veil-cache": "HIT",
            },
          });
        }
        const headers = responseHeaders(cached, "HIT");
        headers.set("content-range", "bytes " + parsed.start + "-" + parsed.end + "/" + total);
        headers.set("content-length", String(parsed.length));
        return new Response(sliceBody(cached.body, parsed.start, parsed.length), { status: 206, headers });
      }
      const headers = responseHeaders(cached, "HIT");
      return new Response(cached.body, { status: 200, headers });
    }
  }

  if (request.method === "HEAD") {
    const upstream = await fetchUpstream(request, range);
    const headers = responseHeaders(upstream, "BYPASS");
    return new Response(null, { status: upstream.status, headers });
  }

  // Range miss: proxy the exact range immediately, then warm the full object
  // in the background so later seeks hit the edge cache.
  if (range && cacheKey) {
    const upstream = await fetchUpstream(request, range);
    if (!upstream.ok) return passthroughHeaders(upstream, "BYPASS");
    const headers = responseHeaders(upstream, "RANGE");
    headers.set("cache-control", "private, no-store");
    const contentRange = upstream.headers.get("content-range");
    if (contentRange) headers.set("content-range", contentRange);
    const total = totalFromContentRange(contentRange);
    if (total > 0 && total <= limit) {
      ctx.waitUntil(warm().catch(() => {}));
    }
    return new Response(upstream.body, { status: upstream.status, headers });
  }

  // Full GET: fetch and cache when possible.
  const upstream = await fetchUpstream(request, null);
  if (!upstream.ok) return passthroughHeaders(upstream, "BYPASS");
  const headers = responseHeaders(upstream, "BYPASS");
  const length = Number(upstream.headers.get("content-length") || 0);
  const kind = mediaKind(upstream.headers.get("content-type"));
  const shouldCache = Boolean(cacheKey && length > 0 && length <= limit && kind !== "other");
  headers.set("x-veil-cache", shouldCache ? "MISS" : "BYPASS");
  const response = new Response(upstream.body, { status: upstream.status, headers });
  if (shouldCache && response.body) {
    ctx.waitUntil(caches.default.put(cacheKey, response.clone()).catch(() => {}));
  }
  return response;
}

async function handleDownload(request, env, ctx) {
  const url = new URL(request.url);
  let raw = "";
  try {
    raw = decodeURIComponent(url.pathname.slice("/downloads/".length));
  } catch {
    return json(400, { ok: false, error: "invalid filename" });
  }
  if (!/^[A-Za-z0-9._-]+$/.test(raw)) return json(400, { ok: false, error: "invalid filename" });
  const versioned = /^(.*)-\d+\.\d+\.\d+(\.[A-Za-z0-9]+)$/.exec(raw);
  const base = versioned ? (versioned[1] ?? "") + (versioned[2] ?? "") : raw;
  const type = base.endsWith(".apk") ? "application/vnd.android.package-archive"
    : base.endsWith(".ipa") ? "application/octet-stream"
    : base.endsWith(".dmg") ? "application/x-apple-diskimage"
    : base.endsWith(".exe") ? "application/vnd.microsoft.portable-executable"
    : base.endsWith(".txt") ? "text/plain; charset=utf-8"
    : "application/octet-stream";
  const cacheKey = new Request("https://cache.veil.media/downloads/" + base, { method: "GET" });
  if (request.method === "GET") {
    const hit = await caches.default.match(cacheKey);
    if (hit) return hit;
  }
  const upstream = await fetchB2(request, env, "downloads/" + base, request.headers.get("range"));
  if (!upstream.ok) return new Response(upstream.body, { status: upstream.status });
  const headers = new Headers();
  for (const name of ["content-length", "content-type", "content-range", "accept-ranges", "etag", "last-modified"]) {
    const value = upstream.headers.get(name);
    if (value) headers.set(name, value);
  }
  headers.set("content-type", type);
  headers.set("content-disposition", 'attachment; filename="' + base + '"');
  headers.set("cache-control", "public, max-age=31536000, immutable");
  headers.set("x-content-type-options", "nosniff");
  const response = new Response(upstream.body, { status: upstream.status, headers });
  if (request.method === "GET" && upstream.status === 200) {
    ctx.waitUntil(caches.default.put(cacheKey, response.clone()).catch(() => {}));
  }
  return response;
}

export default {
  async fetch(request, env, ctx) {
    const url = new URL(request.url);
    if (url.pathname === "/health") return json(200, { ok: true });
    if (url.pathname.startsWith("/api/")) {
      // The API lives on the stable Cloudflare Tunnel. Old app builds still call
      // this Worker; proxy (never redirect) so the Authorization header and
      // WebSocket upgrades survive. This keeps every build working while the
      // quick tunnel is no longer needed.
      const tunnel = String(env.API_ORIGIN || "https://api.peeky.cc").replace(/\/+$/, "");
      const target = tunnel + url.pathname.slice(4) + url.search;
      const init = {
        method: request.method,
        headers: request.headers,
        body: request.method === "GET" || request.method === "HEAD" ? undefined : request.body,
        redirect: "manual",
      };
      try {
        return await fetch(target, init);
      } catch (error) {
        const fallback = String(env.API_FALLBACK || "").replace(/\/+$/, "");
        if (!fallback) throw error;
        return fetch(fallback + url.pathname.slice(4) + url.search, init);
      }
    }
    if (url.pathname === "/upload" || url.pathname.startsWith("/cobalt")) {
      const tunnel = String(env.UPLOAD_TUNNEL || "").replace(/\/+$/, "");
      const fallback = String(env.UPLOAD_FALLBACK || "").replace(/\/+$/, "");
      if (!tunnel && !fallback) return json(503, { ok: false, error: "no origin available" });
      // No health probe here: it was an extra subrequest on every upload and
      // Workers are billed for CPU. Try the tunnel, fall back once on failure.
      const attempts = [];
      if (tunnel) attempts.push(tunnel);
      if (fallback) attempts.push(fallback);
      let lastError = null;
      for (const origin of attempts) {
        const target = url.pathname === "/upload"
          ? origin + "/internal/upload" + url.search
          : origin + url.pathname + url.search;
        try {
          return await fetch(target, {
            method: request.method,
            headers: request.headers,
            body: request.body,
          });
        } catch (error) {
          lastError = error;
        }
      }
      return json(502, { ok: false, error: "upload origin unavailable" });
    }
    if (url.pathname.startsWith("/downloads/")) return handleDownload(request, env, ctx);
    if (url.pathname.startsWith("/m/")) return handleM(request, env, ctx);
    return json(404, { ok: false, error: "not found" });
  },
};
