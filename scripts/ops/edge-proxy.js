// Edge router: one public hostname for both the API and the media gateway.
// Cloudflared points here, so phones only ever talk to media.peeky.cc (which
// they can reach) instead of the AWS-hosted instabox address.
const http = require("node:http");
const net = require("node:net");

const API = { host: "127.0.0.1", port: 8080 };
const GATEWAY = { host: "127.0.0.1", port: 8789 };

function target(url) {
  // API routes include its health endpoints and download page; everything else
  // (media, uploads, cobalt) belongs to the Telegram gateway.
  if (url.startsWith("/v1/")) return API;
  if (url === "/healthz" || url === "/readyz" || url.startsWith("/downloads/")) return API;
  return GATEWAY;
}

const server = http.createServer((req, res) => {
  const upstreamTarget = target(req.url || "/");
  const proxy = http.request(
    {
      host: upstreamTarget.host,
      port: upstreamTarget.port,
      path: req.url,
      method: req.method,
      headers: req.headers,
    },
    (upstream) => {
      res.writeHead(upstream.statusCode || 502, upstream.headers);
      upstream.pipe(res);
    },
  );
  proxy.on("error", () => {
    if (!res.headersSent) res.writeHead(502, { "content-type": "text/plain" });
    res.end("upstream unavailable");
  });
  req.pipe(proxy);
});

server.on("upgrade", (req, socket, head) => {
  const upstreamTarget = target(req.url || "/");
  const upstream = net.connect(upstreamTarget.port, upstreamTarget.host, () => {
    let raw = `${req.method} ${req.url} HTTP/1.1\r\n`;
    for (const [key, value] of Object.entries(req.headers)) {
      if (Array.isArray(value)) {
        for (const item of value) raw += `${key}: ${item}\r\n`;
      } else if (value !== undefined) {
        raw += `${key}: ${value}\r\n`;
      }
    }
    raw += "\r\n";
    upstream.write(raw);
    if (head && head.length) upstream.write(head);
    upstream.pipe(socket);
    socket.pipe(upstream);
  });
  upstream.on("error", () => socket.destroy());
  socket.on("error", () => upstream.destroy());
});

server.listen(8790, "127.0.0.1", () => console.log("veil edge router on 8790"));
