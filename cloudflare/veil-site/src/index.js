import PAGE from "./index.html";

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
    const assetRoute =
      url.pathname === "/mobile/cdn"
        ? { path: "/mobile-cdn.mp4", type: "video/mp4" }
        : url.pathname === "/mobile/cdn.webm"
          ? { path: "/mobile-cdn.webm", type: "video/webm" }
          : url.pathname === "/mobile/poster.jpg"
            ? { path: "/mobile-poster.jpg", type: "image/jpeg" }
            : null;
    if (assetRoute) {
      const asset = await env.ASSETS.fetch(new Request(new URL(assetRoute.path, url), request));
      const headers = new Headers(asset.headers);
      headers.set("content-type", assetRoute.type);
      headers.set("cache-control", "public, max-age=31536000, immutable");
      headers.set("x-content-type-options", "nosniff");
      return new Response(asset.body, { status: asset.status, headers });
    }
    if (url.pathname === "/" || url.pathname === "/index.html") {
      return new Response(request.method === "HEAD" ? null : PAGE, { headers: HTML_HEADERS });
    }
    return new Response("Not found", { status: 404, headers: { "content-type": "text/plain; charset=utf-8" } });
  },
};
