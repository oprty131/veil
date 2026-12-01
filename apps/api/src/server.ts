import os from "node:os";
import Fastify, { type FastifyInstance } from "fastify";
import compress from "@fastify/compress";
import cors from "@fastify/cors";
import multipart from "@fastify/multipart";
import websocket from "@fastify/websocket";
import { createCache, type Cache } from "./cache.js";
import { config, sfuEnabled, telegramEnabled } from "./config.js";
import { errorHandler } from "./errors.js";
import { Hub } from "./realtime/hub.js";
import { registerWebsocket } from "./realtime/ws.js";
import { registerAuthRoutes } from "./routes/auth.js";
import { registerCallRoutes } from "./routes/calls.js";
import { registerDownloadRoutes } from "./routes/downloads.js";
import { registerInternalRoutes } from "./routes/internal.js";
import { registerConversationRoutes } from "./routes/conversations.js";
import { registerMediaRoutes } from "./routes/media.js";
import { registerEmbedRoutes } from "./routes/embed.js";
import { registerMessageRoutes } from "./routes/messages.js";
import { registerScreenRoutes } from "./routes/screen.js";
import { registerMiscRoutes } from "./routes/misc.js";
import { registerServerRoutes } from "./routes/servers.js";
import { registerWebRoutes } from "./routes/web.js";
import { setArchiveCache } from "./services/archive.js";
import { setPresenceCache } from "./services/presence.js";

export type Server = {
  app: FastifyInstance;
  cache: Cache;
  hub: Hub;
};

export async function buildServer(): Promise<Server> {
  const cache = await createCache();
  const hub = new Hub(cache);
  setArchiveCache(cache);
  setPresenceCache(cache);

  const app = Fastify({
    logger: {
      level: process.env.LOG_LEVEL || (config.env === "test" ? "warn" : "info"),
      transport: config.env === "development" ? { target: "pino-pretty", options: { colorize: true, translateTime: "HH:MM:ss" } } : undefined,
    },
    bodyLimit: 2 * 1024 * 1024,
    trustProxy: true,
  });

  // JSON pages (chat history, conversation lists) compress well over mobile.
  // Ops can tell which host served a request without reading logs.
  app.addHook("onSend", async (_req, reply, payload) => {
    reply.header("x-veil-node", process.env.VEIL_NODE_NAME || os.hostname());
    return payload;
  });
  await app.register(compress, { global: true, threshold: 1024, encodings: ["gzip", "deflate"] });
  await app.register(cors, { origin: true, credentials: true });
  await app.register(websocket, { options: { maxPayload: 1024 * 1024 } });
  await app.register(multipart, {
    limits: { fileSize: config.maxUploadBytes, files: 1, fields: 10, parts: 12 },
  });

  app.setErrorHandler(errorHandler);
  app.addHook("onRequest", async (req) => {
    if (config.env !== "test" && req.url !== "/healthz") {
      req.log.info({ method: req.method, url: req.url.split("?")[0] }, "request");
    }
  });

  registerMiscRoutes(app, { cache });
  registerDownloadRoutes(app);
  registerWebRoutes(app);
  registerAuthRoutes(app, { cache, hub });
  registerConversationRoutes(app, { cache, hub });
  registerServerRoutes(app, { cache });
  registerMessageRoutes(app, { cache, hub });
  registerEmbedRoutes(app, { cache });
  registerMediaRoutes(app, { cache });
  registerCallRoutes(app, { cache, hub });
  registerScreenRoutes(app, { cache });
  registerInternalRoutes(app, { hub });
  registerWebsocket(app, { cache, hub });

  app.addHook("onClose", async () => {
    hub.close();
    await cache.close();
  });

  console.log(
    "[api] sfu=" + (sfuEnabled() ? "on" : "off") + " telegram=" + (telegramEnabled() ? "on" : "off"),
  );

  return { app, cache, hub };
}