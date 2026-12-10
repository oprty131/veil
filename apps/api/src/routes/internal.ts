import { timingSafeEqual } from "node:crypto";
import type { FastifyInstance } from "fastify";
import { z } from "zod";
import { config } from "../config.js";
import { parse } from "../errors.js";
import { appendScreenEvent, screenSessionForPeer } from "../services/screenShare.js";
import { markMediaJoined } from "../services/calls.js";
import { memberIds } from "../services/conversations.js";
import type { Hub } from "../realtime/hub.js";

const SfuEvent = z.object({
  callId: z.string().min(1).max(100),
  userId: z.string().min(1).max(100),
  data: z.record(z.string(), z.unknown()),
});

function secretMatches(provided: string | string[] | undefined): boolean {
  if (typeof provided !== "string" || !config.sfu.callbackSecret) return false;
  const a = Buffer.from(provided);
  const b = Buffer.from(config.sfu.callbackSecret);
  return a.length === b.length && timingSafeEqual(a, b);
}

/** Internal SFU -> API callback. Never exposed to clients. */
export function registerInternalRoutes(app: FastifyInstance, deps: { hub: Hub }): void {
  app.post("/internal/sfu/event", async (req, reply) => {
    if (!secretMatches(req.headers["x-veil-sfu-secret"])) {
      return reply.status(401).send({ error: { code: "unauthorized", message: "Unauthorized" } });
    }
    const input = parse(SfuEvent, req.body);
    if (JSON.stringify(input.data).length > 128 * 1024) {
      return reply.status(400).send({ error: { code: "bad_request", message: "Signal payload too large" } });
    }
    // The media server has accepted this peer's publisher connection. Reconcile
    // the backend participant row from that fact before relaying anything, so
    // both clients receive the same joined-participant list.
    if (input.data.type === "sfu-joined") {
      const userId = input.userId.split(":")[0];
      const call = await markMediaJoined(input.callId, userId).catch(() => null);
      if (call) {
        const ids = await memberIds(call.conversationId).catch(() => []);
        if (ids.length) await deps.hub.deliver(ids, { t: "call.state", call }).catch(() => undefined);
        await deps.hub.notifyCallPresence(userId).catch(() => undefined);
      }
      return reply.status(204).send();
    }
    // Signals for the Broadcast Upload Extension are stored on its
    // short-lived session instead of a WebSocket, because App Groups are not
    // available on free Apple IDs.
    if (input.userId.endsWith(":screen")) {
      const session = await screenSessionForPeer(input.callId, input.userId);
      if (session) await appendScreenEvent(session.token, input.data);
      return reply.status(204).send();
    }
    await deps.hub.deliver([input.userId], {
      t: "call.signal",
      callId: input.callId,
      from: "sfu",
      data: input.data,
    });
    return reply.status(204).send();
  });
}
