// Edge router: one public hostname for the API, the Telegram gateway and media.
// Cloudflared points here, so clients only talk to api.peeky.cc.
//
// API requests are balanced across API_TARGETS (comma separated host:port), so
// the API can scale to several local workers. Gateway traffic (uploads, media,
// cobalt) stays on GATEWAY_PORT.
const http = require("node:http");
const net = require("node:net");

const API_TARGETS = (process.env.API_TARGETS || "127.0.0.1:8080,127.0.0.1:8081")
  .split(",")
  .map((entry) => {
    const [host, port] = entry.trim().split(":");
    return { host: host || "127.0.0.1", port: Number(port || 8080) };
  })
  .filter((target) => Number.isFinite(target.port) && target.port > 0);

let apiCursor = 0;
function nextApi() {
  const target = API_TARGETS[apiCursor % API_TARGETS.length];
  apiCursor += 1;
  return target;
}

const GATEWAY = { host: "127.0.0.1", port: Number(process.env.GATEWAY_PORT || 8789) };

function isApiPath(url) {
  return (
    url.startsWith("/v1/") ||
    url === "/healthz" ||
    url === "/readyz" ||
    url.startsWith("/downloads/")
  );
}

function route(url) {
  return isApiPath(url) ? { kind: "api", target: nextApi() } : { kind: "gateway", target: GATEWAY };
}

function forward(req, res, target, attempt) {
  const upstream = http.request(
    {
      host: target.host,
      port: target.port,
      path: req.url,
      method: req.method,
      headers: req.headers,
    },
    (response) => {
      // Media is a public, signed resource: the cache request requires a
      // permissive CORS header and no cookies (Set-Cookie defeats caching).
      if ((req.url || "").startsWith("/m/")) {
        response.headers["access-control-allow-origin"] = "*";
        delete response.headers["set-cookie"];
      }
      res.writeHead(response.statusCode || 502, response.headers);
      response.pipe(res);
    },
  );
  upstream.on("error", () => {
    // One retry on the next API worker keeps a dead worker from failing a
    // request that another worker can serve.
    if (isApiPath(req.url || "/") && attempt === 0 && API_TARGETS.length > 1) {
      forward(req, res, nextApi(), attempt + 1);
      return;
    }
    if (!res.headersSent) res.writeHead(502, { "content-type": "text/plain" });
    res.end("upstream unavailable");
  });
  req.pipe(upstream);
}

const server = http.createServer((req, res) => {
  const { target } = route(req.url || "/");
  forward(req, res, target, 0);
});

server.on("upgrade", (req, socket, head) => {
  const { target } = route(req.url || "/");
  const upstream = net.connect(target.port, target.host, () => {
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

server.listen(Number(process.env.EDGE_PORT || 8790), "127.0.0.1", () =>
  console.log(`veil edge router on 8790 -> api [${API_TARGETS.map((t) => t.port).join(", ")}], gateway ${GATEWAY.port}`),
);
