import type { FastifyInstance } from "fastify";
import { z } from "zod";
import { PushTokenInput } from "@veil/protocol";
import { b2Enabled, config, livekitEnabled, telegramEnabled } from "../config.js";
import type { Cache } from "../cache.js";
import { one, q } from "../db/index.js";
import { parse } from "../errors.js";
import { makeAuthenticate } from "../http/auth.js";
import { checkTelegram } from "../services/telegram.js";

export function registerMiscRoutes(app: FastifyInstance, deps: { cache: Cache }): void {
  const authenticate = makeAuthenticate({ cache: deps.cache });

  app.get("/healthz", async () => ({ ok: true, uptime: process.uptime() }));

  app.get("/readyz", async (_req, reply) => {
    const checks: Record<string, unknown> = {};
    let ok = true;
    try {
      await one("select 1 as ok");
      checks.postgres = "ok";
    } catch (err) {
      checks.postgres = (err as Error).message;
      ok = false;
    }
    checks.valkey = deps.cache.distributed ? "ok" : "memory";
    checks.telegram = telegramEnabled() ? "configured" : "disabled";
    checks.livekit = livekitEnabled() ? "configured" : "disabled";
    checks.b2 = b2Enabled() ? "configured" : "disabled";
    checks.memoryMb = Math.round(process.memoryUsage().rss / 1024 / 1024);
    await reply.status(ok ? 200 : 503).send({ ok, checks, version: "0.1.0" });
  });

  app.post("/v1/push-tokens", { preHandler: authenticate }, async (req) => {
    const input = parse(PushTokenInput, req.body);
    await q(
      "insert into push_tokens (token, user_id, device_id, platform, last_used_at) values ($1,$2,$3,$4, now()) " +
        "on conflict (token) do update set user_id = excluded.user_id, device_id = excluded.device_id, platform = excluded.platform, last_used_at = now()",
      [input.token, req.auth!.sub, input.deviceId, input.platform],
    );
    return { ok: true, enabled: config.expoPushEnabled };
  });

  app.delete("/v1/push-tokens/:token", { preHandler: authenticate }, async (req) => {
    const { token } = z.object({ token: z.string() }).parse(req.params);
    await q("delete from push_tokens where token = $1 and user_id = $2", [token, req.auth!.sub]);
    return { ok: true };
  });

  app.post("/v1/archive/check", { preHandler: authenticate }, async () => {
    return checkTelegram();
  });
}
