import type { FastifyInstance } from "fastify";
import { z } from "zod";
import { CallStartInput } from "@veil/protocol";
import { iceServers, livekitEnabled } from "../config.js";
import type { Cache } from "../cache.js";
import { parse } from "../errors.js";
import { makeAuthenticate } from "../http/auth.js";
import type { Hub } from "../realtime/hub.js";
import {
  acceptCall,
  endCall,
  getCall,
  leaveCall,
  livekitToken,
  rejectCall,
  startCall,
} from "../services/calls.js";
import { memberIds } from "../services/conversations.js";
import { publicUserById } from "../auth/service.js";

export function registerCallRoutes(app: FastifyInstance, deps: { cache: Cache; hub: Hub }): void {
  const authenticate = makeAuthenticate({ cache: deps.cache });

  app.get("/v1/calls/ice", { preHandler: authenticate }, async () => ({
    iceServers: iceServers(),
    livekit: livekitEnabled(),
  }));

  app.post("/v1/calls", { preHandler: authenticate }, async (req) => {
    const input = parse(CallStartInput, req.body);
    const call = await startCall(req.auth!.sub, input.conversationId, input.mode);
    const ids = await memberIds(input.conversationId);
    await deps.hub.deliver(ids.filter((id) => id !== req.auth!.sub), { t: "call.ring", call });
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
    return call;
  });

  app.post("/v1/calls/:id/reject", { preHandler: authenticate }, async (req) => {
    const { id } = z.object({ id: z.string() }).parse(req.params);
    const call = await rejectCall(id, req.auth!.sub);
    const ids = await memberIds(call.conversationId);
    await deps.hub.deliver(ids, { t: "call.state", call });
    return call;
  });

  app.post("/v1/calls/:id/end", { preHandler: authenticate }, async (req) => {
    const { id } = z.object({ id: z.string() }).parse(req.params);
    const call = await endCall(id, req.auth!.sub);
    const ids = await memberIds(call.conversationId);
    await deps.hub.deliver(ids, { t: "call.state", call });
    return call;
  });

  app.post("/v1/calls/:id/leave", { preHandler: authenticate }, async (req) => {
    const { id } = z.object({ id: z.string() }).parse(req.params);
    const call = await leaveCall(id, req.auth!.sub);
    const ids = await memberIds(call.conversationId);
    await deps.hub.deliver(ids, { t: "call.state", call });
    return call;
  });

  app.post("/v1/calls/:id/token", { preHandler: authenticate }, async (req) => {
    const { id } = z.object({ id: z.string() }).parse(req.params);
    const user = await publicUserById(req.auth!.sub);
    const token = await livekitToken(id, req.auth!.sub, user?.displayName ?? "Guest");
    return { ...token, iceServers: iceServers(), provider: livekitEnabled() ? "livekit" : "mesh" };
  });
}
