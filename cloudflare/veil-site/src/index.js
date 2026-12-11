// The page is a static asset in ./public, so Cloudflare serves it from the edge
// without invoking this Worker (zero Worker CPU for the marketing page).

const HTML_HEADERS = {
  "content-type": "text/html; charset=utf-8",
  "cache-control": "no-cache",
  "x-content-type-options": "nosniff",
};

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    if (request.method !== "GET" && request.method !== "HEAD") {
      return new Response("Method not allowed", { status: 405, headers: { allow: "GET, HEAD" } });
    }
    const assetRoute = url.pathname === "/mobile/cdn"
      ? { path: "/mobile-cdn.webp", type: "image/webp" }
      : null;
    if (assetRoute) {
      const asset = await env.ASSETS.fetch(new Request(new URL(assetRoute.path, url), request));
      const headers = new Headers(asset.headers);
      headers.set("content-type", assetRoute.type);
      headers.set("cache-control", "public, max-age=31536000, immutable");
      headers.set("x-content-type-options", "nosniff");
      return new Response(asset.body, { status: asset.status, headers });
    }
    if (url.pathname.startsWith("/screenshots/")) {
      const asset = await env.ASSETS.fetch(new Request(url.pathname, request));
      const headers = new Headers(asset.headers);
      headers.set("cache-control", "public, max-age=86400");
      headers.set("x-content-type-options", "nosniff");
      return new Response(asset.body, { status: asset.status, headers });
    }
    if (url.pathname.startsWith("/downloads/")) {
      // Release files are served by the API (range support + checksums). They
      // are versioned, so the edge may keep them for a year.
      const target = "https://api.peeky.cc" + url.pathname;
      const response = await fetch(new Request(target, request));
      const headers = new Headers(response.headers);
      headers.set("cache-control", "public, max-age=31536000, immutable");
      return new Response(response.body, { status: response.status, headers });
    }
    return new Response("Not found", { status: 404, headers: { "content-type": "text/plain; charset=utf-8" } });
  },
};
