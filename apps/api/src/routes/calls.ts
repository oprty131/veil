import type { FastifyInstance } from "fastify";
import { z } from "zod";
import { CallStartInput } from "@veil/protocol";
import { config, iceServers, sfuEnabled } from "../config.js";
import type { Cache } from "../cache.js";
import { one } from "../db/index.js";
import { badRequest, parse } from "../errors.js";
import { makeAuthenticate } from "../http/auth.js";
import type { Hub } from "../realtime/hub.js";
import {
  acceptCall,
  callSummary,
  endCall,
  getCall,
  leaveCall,
  rejectCall,
  rejoinCall,
  startCall,
  activeCalls,
  expireDormantCalls,
  expireRingingInvites,
  peerCallPresence,
} from "../services/calls.js";
import { memberIds } from "../services/conversations.js";
import { sendSfuSignal } from "../services/sfu.js";
import { invalidateMessagePageCache, sendMessage } from "../services/messages.js";
import { sendPush } from "../services/push.js";
import { randomUUID } from "node:crypto";

export function registerCallRoutes(app: FastifyInstance, deps: { cache: Cache; hub: Hub }): void {
  const authenticate = makeAuthenticate({ cache: deps.cache });

  // An unanswered invitation should stop ringing, but it must not end the
  // caller's session or write a Call Ended log. The caller remains in an
  // ongoing (solo) call until they explicitly leave.
  const ringSweeper = setInterval(() => {
    void (async () => {
      const updated = await expireRingingInvites(35).catch(() => []);
      for (const call of updated) {
        const ids = await memberIds(call.conversationId).catch(() => []);
        if (ids.length) await deps.hub.deliver(ids, { t: "call.state", call }).catch(() => {});
      }
    })();
  }, 10_000);
  ringSweeper.unref?.();
  app.addHook("onClose", async () => clearInterval(ringSweeper));

  // A room left by its last participant stays rejoinable for three minutes.
  // Only when that window expires does it become a real finished call.
  const dormantSweeper = setInterval(() => {
    void (async () => {
      const expired = await expireDormantCalls().catch(() => []);
      for (const call of expired) {
        const ids = await memberIds(call.conversationId).catch(() => []);
        if (ids.length) await deps.hub.deliver(ids, { t: "call.state", call }).catch(() => {});
        try {
          const sent = await sendMessage({
            userId: call.initiatorId || call.participants[0]?.userId || "",
            conversationId: call.conversationId,
            clientId: randomUUID(),
            type: "call",
            body: { text: callSummary(call), callId: call.id },
          });
          if (sent.created) {
            await invalidateMessagePageCache(deps.cache, call.conversationId);
            await deps.hub.deliver(sent.members, { t: "message.new", message: sent.message });
          }
        } catch { /* state is authoritative even if the log fails */ }
      }
    })();
  }, 30_000);
  dormantSweeper.unref?.();
  app.addHook("onClose", async () => clearInterval(dormantSweeper));

  app.get("/v1/calls/ice", { preHandler: authenticate }, async () => ({
    iceServers: iceServers(),
    sfu: sfuEnabled(),
  }));

  app.get("/v1/calls/active", { preHandler: authenticate }, async (req) => {
    return activeCalls(req.auth!.sub);
  });

  app.get("/v1/calls/presence", { preHandler: authenticate }, async (req) => {
    return peerCallPresence(req.auth!.sub);
  });

  app.post("/v1/calls", { preHandler: authenticate }, async (req) => {
    const input = parse(CallStartInput, req.body);
    const call = await startCall(req.auth!.sub, input.conversationId, input.mode);
    const ids = await memberIds(input.conversationId);
    const invited = call.participants
      .filter((p) => p.userId !== req.auth!.sub && p.state === "invited")
      .map((p) => p.userId);
    await deps.hub.deliver(invited, { t: "call.ring", call });
    // The caller's other devices need the authoritative room state too. This
    // is what turns a call from a local screen into a server-synchronized
    // "Call ongoing" state everywhere, without auto-joining media.
    await deps.hub.deliver(ids, { t: "call.state", call });
    await deps.hub.notifyCallPresence(req.auth!.sub).catch(() => undefined);
    // Calls started through REST (the mobile clients) used to ring only on
    // the live socket. A killed app therefore missed the call completely.
    const caller = await one<{ display_name: string }>(
      "select display_name from users where id = $1",
      [req.auth!.sub],
    ).catch(() => null);
    void sendPush(invited, {
      title: "Incoming Veil call",
      body: `${caller?.display_name ?? "Someone"} is calling (${call.mode === "video" ? "video" : "voice"})`,
      data: {
        kind: "call",
        callId: call.id,
        conversationId: call.conversationId,
      },
      channel: "calls-v2",
    });
    return call;
  });

  app.get("/v1/calls/:id", { preHandler: authenticate }, async (req) => {
    const { id } = z.object({ id: z.string() }).parse(req.params);
    return getCall(id, req.auth!.sub);
  });

  app.post("/v1/calls/:id/accept", { preHandler: authenticate }, async (req) => {
    const { id } = z.object({ id: z.string() }).parse(req.params);
    const call = await acceptCall(id, req.auth!.sub);
    const ids = await memberIds(call.conversationId);
    await deps.hub.deliver(ids, { t: "call.state", call });
    await deps.hub.notifyCallPresence(req.auth!.sub).catch(() => undefined);
    return call;
  });

  app.post("/v1/calls/:id/rejoin", { preHandler: authenticate }, async (req) => {
    const { id } = z.object({ id: z.string() }).parse(req.params);
    const call = await rejoinCall(id, req.auth!.sub);
    const ids = await memberIds(call.conversationId);
    await deps.hub.deliver(ids, { t: "call.state", call });
    await deps.hub.notifyCallPresence(req.auth!.sub).catch(() => undefined);
    return call;
  });

  app.post("/v1/calls/:id/reject", { preHandler: authenticate }, async (req) => {
    const { id } = z.object({ id: z.string() }).parse(req.params);
    const result = await rejectCall(id, req.auth!.sub);
    const call = result.call;
    const ids = await memberIds(call.conversationId);
    await deps.hub.deliver(ids, { t: "call.state", call });
    await deps.hub.notifyCallPresence(req.auth!.sub).catch(() => undefined);
    // Only the transition to `ended` writes a log. Writing "Declined" here and
    // "Missed" when the caller hung up produced two bubbles for one call.
    if (result.transitioned) {
      try {
        const sent = await sendMessage({
          userId: req.auth!.sub,
          conversationId: call.conversationId,
          clientId: randomUUID(),
          type: "call",
          body: { text: callSummary(call), callId: call.id },
        });
        if (sent.created) {
          // listMessages caches the latest page; without this the new call log
          // stays invisible to both callers until the cache expires.
          await invalidateMessagePageCache(deps.cache, call.conversationId);
          await deps.hub.deliver(sent.members, { t: "message.new", message: sent.message });
        }
      } catch { /* the call state above is still authoritative */ }
    }
    return call;
  });

  app.post("/v1/calls/:id/end", { preHandler: authenticate }, async (req) => {
    const { id } = z.object({ id: z.string() }).parse(req.params);
    const result = await endCall(id, req.auth!.sub);
    const call = result.call;
    // The backend room is per participant. Close this account's SFU peer now
    // instead of waiting for the client's `leave` frame (which could be lost),
    // so the next call never inherits a stale publisher session.
    await sendSfuSignal(call.id, req.auth!.sub, { type: "leave" }, 2_000).catch(() => undefined);
    const ids = await memberIds(call.conversationId);
    await deps.hub.deliver(ids, { t: "call.state", call });
    await deps.hub.notifyCallPresence(req.auth!.sub).catch(() => undefined);
    if (result.transitioned) {
      try {
        const sent = await sendMessage({
          userId: req.auth!.sub,
          conversationId: call.conversationId,
          clientId: randomUUID(),
          type: "call",
          body: { text: callSummary(call), callId: call.id },
        });
        if (sent.created) {
          // listMessages caches the latest page; without this the new call log
          // stays invisible to both callers until the cache expires.
          await invalidateMessagePageCache(deps.cache, call.conversationId);
          await deps.hub.deliver(sent.members, { t: "message.new", message: sent.message });
        }
      } catch { /* call state is authoritative even if the log message fails */ }
    }
    return call;
  });

  app.post("/v1/calls/:id/leave", { preHandler: authenticate }, async (req) => {
    const { id } = z.object({ id: z.string() }).parse(req.params);
    const result = await leaveCall(id, req.auth!.sub);
    const call = result.call;
    await sendSfuSignal(call.id, req.auth!.sub, { type: "leave" }, 2_000).catch(() => undefined);
    const ids = await memberIds(call.conversationId);
    await deps.hub.deliver(ids, { t: "call.state", call });
    await deps.hub.notifyCallPresence(req.auth!.sub).catch(() => undefined);
    if (result.transitioned) {
      try {
        const sent = await sendMessage({
          userId: req.auth!.sub,
          conversationId: call.conversationId,
          clientId: randomUUID(),
          type: "call",
          body: { text: callSummary(call), callId: call.id },
        });
        if (sent.created) {
          await invalidateMessagePageCache(deps.cache, call.conversationId);
          await deps.hub.deliver(sent.members, { t: "message.new", message: sent.message });
        }
      } catch { /* call state is authoritative even if the log message fails */ }
    }
    return call;
  });

  app.post("/v1/calls/:id/token", { preHandler: authenticate }, async (req) => {
    const { id } = z.object({ id: z.string() }).parse(req.params);
    const call = await getCall(id, req.auth!.sub);
    if (call.status !== "ringing" && call.status !== "active") throw badRequest("This call has already ended");
    if (call.provider === "sfu" && !sfuEnabled()) throw badRequest("Calling is not configured on this server");
    if (call.provider !== "sfu" && call.provider !== "mesh") throw badRequest("Unsupported call provider");
    return {
      provider: call.provider,
      iceServers: iceServers(),
      url: call.provider === "sfu" ? (config.sfu.publicUrl || null) : null,
    };
  });
}
