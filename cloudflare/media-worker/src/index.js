import { AwsClient } from "aws4fetch";

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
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
    const aws = new AwsClient({
      accessKeyId: env.B2_KEY_ID,
      secretAccessKey: env.B2_APPLICATION_KEY,
      service: "s3",
      region: env.B2_REGION || "us-west-004",
    });

    const upstreamHeaders = {};
    if (range) upstreamHeaders.range = range;
    const objectUrl = b2Url(env, signed.key);

    if (request.method === "HEAD") {
      const upstream = await aws.fetch(objectUrl, { method: "HEAD", headers: upstreamHeaders });
      const headers = responseHeaders(upstream, signed);
      headers.set("cache-control", "no-store");
      return new Response(null, { status: upstream.status, headers });
    }

    // Byte ranges are forwarded without caching. The player gets correct seeking,
    // while a normal full-object request is cached at the edge.
    if (range) {
      const upstream = await aws.fetch(objectUrl, { method: "GET", headers: upstreamHeaders });
      const headers = responseHeaders(upstream, signed);
      headers.set("cache-control", "private, no-store");
      headers.set("x-veil-cache", "RANGE");
      return new Response(upstream.body, { status: upstream.status, headers });
    }

    const cache = caches.default;
    const cacheKey = new Request("https://media.peeky.cc/m/" + encodeURIComponent(id) + "?k=" + encodeURIComponent(signed.key), { method: "GET" });
    const hit = await cache.match(cacheKey);
    if (hit) {
      const headers = new Headers(hit.headers);
      headers.set("cache-control", "public, max-age=3600");
      headers.set("x-veil-cache", "HIT");
      return new Response(hit.body, { status: hit.status, headers });
    }

    const upstream = await aws.fetch(objectUrl, { method: "GET", headers: upstreamHeaders });
    const headers = responseHeaders(upstream, signed);
    headers.set("cache-control", "public, max-age=3600, s-maxage=3600");
    headers.set("x-veil-cache", upstream.ok ? "MISS" : "ERROR");

    if (!upstream.ok) {
      headers.set("cache-control", "no-store");
      return new Response(upstream.body, { status: upstream.status, headers });
    }

    const response = new Response(upstream.body, { status: 200, headers });
    ctx.waitUntil(cache.put(cacheKey, response.clone()).catch(() => {}));
    return response;
  },
};
