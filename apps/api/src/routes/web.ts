import { readFileSync } from "node:fs";
import type { FastifyInstance, FastifyReply, FastifyRequest } from "fastify";

function asset(name: string, fallback: string): string {
  try {
    return readFileSync(new URL("../web/" + name, import.meta.url), "utf8");
  } catch {
    return fallback;
  }
}

function binaryAsset(name: string): Buffer | null {
  try {
    return readFileSync(new URL("../web/" + name, import.meta.url));
  } catch {
    return null;
  }
}

const html = asset("client.html", "<!doctype html><title>Veil</title><h1>Veil</h1><p>Web client unavailable.</p>");
const js = asset("client.js", "");
const favicon = binaryAsset("favicon.png");

export function registerWebRoutes(app: FastifyInstance): void {
  const page = async (_req: FastifyRequest, reply: FastifyReply) =>
    reply.type("text/html; charset=utf-8").header("cache-control", "no-store").send(html);

  app.get("/", page);
  app.get("/app", page);
  app.get("/app.js", async (_req, reply) =>
    reply.type("text/javascript; charset=utf-8").header("cache-control", "no-store").send(js),
  );
  app.get("/favicon.png", async (_req, reply) => {
    if (!favicon) return reply.status(404).send();
    return reply.type("image/png").header("cache-control", "public, max-age=86400").send(favicon);
  });
  app.get("/favicon.ico", async (_req, reply) => reply.status(204).send());
}