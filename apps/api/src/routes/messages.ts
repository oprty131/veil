import type { FastifyInstance } from "fastify";
import { z } from "zod";
import type { Cache } from "../cache.js";
import { parse } from "../errors.js";
import { makeAuthenticate } from "../http/auth.js";
import type { Hub } from "../realtime/hub.js";
import { deleteMessage, editMessage, getMessageById, invalidateMessagePageCache } from "../services/messages.js";
import { memberIds } from "../services/conversations.js";

export function registerMessageRoutes(app: FastifyInstance, deps: { cache: Cache; hub: Hub }): void {
  const authenticate = makeAuthenticate({ cache: deps.cache });

  app.get("/v1/messages/:id", { preHandler: authenticate }, async (req) => {
    const { id } = z.object({ id: z.string() }).parse(req.params);
    return getMessageById(req.auth!.sub, id);
  });

  app.patch("/v1/messages/:id", { preHandler: authenticate }, async (req) => {
    const { id } = z.object({ id: z.string() }).parse(req.params);
    const input = parse(z.object({ text: z.string().min(1).max(8000) }), req.body);
    const message = await editMessage(req.auth!.sub, id, input.text);
    await invalidateMessagePageCache(deps.cache, message.conversationId);
    const ids = await memberIds(message.conversationId);
    await deps.hub.deliver(ids, { t: "message.updated", message });
    return message;
  });

  app.delete("/v1/messages/:id", { preHandler: authenticate }, async (req) => {
    const { id } = z.object({ id: z.string() }).parse(req.params);
    const message = await deleteMessage(req.auth!.sub, id);
    await invalidateMessagePageCache(deps.cache, message.conversationId);
    const ids = await memberIds(message.conversationId);
    await deps.hub.deliver(ids, { t: "message.updated", message });
    return message;
  });
}
