import type { FastifyInstance } from "fastify";
import { z } from "zod";
import type { Cache } from "../cache.js";
import { badRequest, parse } from "../errors.js";
import { makeAuthenticate } from "../http/auth.js";
import { sendSfuSignal } from "../services/sfu.js";
import {
  appendScreenEvent,
  createScreenSession,
  endScreenSession,
  getScreenSession,
  screenEvents,
  screenSessionPayload,
  touchScreenSession,
} from "../services/screenShare.js";

/**
 * HTTP signaling bridge for the iOS Broadcast Upload Extension.
 *
 * The main app never passes video through an App Group. It only creates a
 * short-lived session; the extension fetches that session and uses these
 * endpoints to exchange SDP/ICE with the Pion SFU.
 */
export function registerScreenRoutes(app: FastifyInstance, deps: { cache: Cache }): void {
  const authenticate = makeAuthenticate({ cache: deps.cache });

  app.post("/v1/calls/:id/screen-session", { preHandler: authenticate }, async (req) => {
    const { id } = z.object({ id: z.string() }).parse(req.params);
    return createScreenSession(id, req.auth!.sub);
  });

  app.get("/v1/screen-sessions/:token", async (req, reply) => {
    const { token } = z.object({ token: z.string() }).parse(req.params);
    const payload = await screenSessionPayload(token);
    if (!payload) return reply.status(404).send({ error: { code: "not_found", message: "Screen session expired" } });
    return payload;
  });

  app.post("/v1/screen-sessions/:token/signal", async (req) => {
    const { token } = z.object({ token: z.string() }).parse(req.params);
    const input = parse(z.object({ data: z.record(z.string(), z.unknown()) }), req.body);
    if (JSON.stringify(input.data).length > 128 * 1024) throw badRequest("Signal payload too large");
    const session = await getScreenSession(token);
    if (!session) throw badRequest("Screen session expired");
    if (session.status === "ended") throw badRequest("Screen session ended");
    await sendSfuSignal(session.call_id, session.peer_id, input.data);
    await touchScreenSession(token);
    return { ok: true };
  });

  app.get("/v1/screen-sessions/:token/events", async (req) => {
    const { token } = z.object({ token: z.string() }).parse(req.params);
    const { after } = z.object({ after: z.coerce.number().int().nonnegative().default(0) }).parse(req.query);
    const session = await getScreenSession(token);
    if (!session) return { events: [], status: "ended" };
    const events = await screenEvents(token, after);
    // The extension polls while it is alive; that is our heartbeat. A crashed
    // broadcast stops polling and the token expires ten minutes later.
    if (session.status !== "ended") await touchScreenSession(token);
    return { events, status: session.status };
  });

  app.post("/v1/screen-sessions/:token/end", async (req) => {
    const { token } = z.object({ token: z.string() }).parse(req.params);
    await endScreenSession(token);
    return { ok: true };
  });

  app.post("/v1/screen-sessions/:token/event", async (req) => {
    const { token } = z.object({ token: z.string() }).parse(req.params);
    const input = parse(z.object({ data: z.record(z.string(), z.unknown()) }), req.body);
    const session = await getScreenSession(token);
    if (!session) throw badRequest("Screen session expired");
    await appendScreenEvent(token, input.data);
    return { ok: true };
  });
}
