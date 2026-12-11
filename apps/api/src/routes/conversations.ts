import type { FastifyInstance } from "fastify";
import { z } from "zod";
import { CreateConversationInput, ListMessagesQuery, MessageBody, MessageType } from "@veil/protocol";
import type { Cache } from "../cache.js";
import { config, telegramEnabled, telegramGatewayEnabled } from "../config.js";
import { one, q } from "../db/index.js";
import { badRequest, forbidden, notFound, parse, unavailable } from "../errors.js";
import { makeAuthenticate } from "../http/auth.js";
import type { Hub } from "../realtime/hub.js";
import { archiveConversation, archiveStats } from "../services/archive.js";
import {
  addMembers,
  cachedMemberIds,
  createConversation,
  getConversation,
  invalidateMembers,
  leaveConversation,
  listConversations,
  setMuted,
} from "../services/conversations.js";
import { invalidateMessagePageCache, listMessages, sendMessage } from "../services/messages.js";
import { sendPush } from "../services/push.js";
import type { MessageDto } from "@veil/protocol";

type Deps = { cache: Cache; hub: Hub };

const MessageInput = z.object({
  clientId: z.string().min(1).max(64),
  type: MessageType.default("text"),
  body: MessageBody.default({}),
  replyTo: z.string().nullable().optional(),
});

const PatchConversation = z.object({
  title: z.string().min(1).max(80).optional(),
  retentionDays: z.number().int().min(1).max(3650).nullable().optional(),
  mutedUntil: z.string().datetime().nullable().optional(),
});

function messagePreview(message: MessageDto): string {
  if (message.type === "text") return message.body.text ?? "New message";
  if (message.type === "image") return message.body.caption ?? "Photo";
  if (message.type === "video") return message.body.caption ?? "Video";
  if (message.type === "audio") return "Voice message";
  if (message.type === "file") return message.body.caption ?? "File";
  if (message.type === "call") return message.body.text ?? "Call";
  return "New message";
}

export function registerConversationRoutes(app: FastifyInstance, deps: Deps): void {
  const authenticate = makeAuthenticate({ cache: deps.cache });

  app.get("/v1/conversations", { preHandler: authenticate }, async (req) => {
    return listConversations(req.auth!.sub);
  });

  app.post("/v1/conversations", { preHandler: authenticate }, async (req) => {
    const input = parse(CreateConversationInput, req.body);
    return createConversation(req.auth!.sub, input);
  });

  app.get("/v1/conversations/:id", { preHandler: authenticate }, async (req) => {
    const { id } = z.object({ id: z.string() }).parse(req.params);
    return getConversation(req.auth!.sub, id);
  });

  app.patch("/v1/conversations/:id", { preHandler: authenticate }, async (req) => {
    const { id } = z.object({ id: z.string() }).parse(req.params);
    const input = parse(PatchConversation, req.body);
    const member = await one<{ role: string }>(
      "select role from conversation_members where conversation_id = $1 and user_id = $2",
      [id, req.auth!.sub],
    );
    if (!member) throw forbidden("You are not a member of this conversation");

    if (input.mutedUntil !== undefined) await setMuted(req.auth!.sub, id, input.mutedUntil);
    if (input.title !== undefined || input.retentionDays !== undefined) {
      if (member.role === "member") throw forbidden("Only owners or admins can edit the conversation");
      await q("update conversations set title = coalesce($1, title), retention_days = $2 where id = $3", [
        input.title ?? null,
        input.retentionDays === undefined ? null : input.retentionDays,
        id,
      ]);
    }
    return getConversation(req.auth!.sub, id);
  });

  app.post("/v1/conversations/:id/members", { preHandler: authenticate }, async (req) => {
    const { id } = z.object({ id: z.string() }).parse(req.params);
    const input = z.object({ memberIds: z.array(z.string()).min(1).max(100) }).parse(req.body);
    const conversation = await addMembers(req.auth!.sub, id, input.memberIds);
    await invalidateMembers(deps.cache, id);
    return conversation;
  });

  app.delete("/v1/conversations/:id/members/me", { preHandler: authenticate }, async (req) => {
    const { id } = z.object({ id: z.string() }).parse(req.params);
    await leaveConversation(req.auth!.sub, id);
    await invalidateMembers(deps.cache, id);
    return { ok: true };
  });

  app.post("/v1/conversations/:id/read", { preHandler: authenticate }, async (req) => {
    const { id } = z.object({ id: z.string() }).parse(req.params);
    const input = z.object({ upToSeq: z.string().regex(/^\d+$/) }).parse(req.body);
    await q(
      "update conversation_members set last_read_seq = greatest(last_read_seq, $1), last_delivered_seq = greatest(last_delivered_seq, $1) where conversation_id = $2 and user_id = $3",
      [input.upToSeq, id, req.auth!.sub],
    );
    await deps.hub.broadcastToConversation(
      id,
      { t: "read", conversationId: id, userId: req.auth!.sub, upToSeq: input.upToSeq },
      req.auth!.sub,
    );
    return { ok: true };
  });

  app.get("/v1/conversations/:id/messages", { preHandler: authenticate }, async (req) => {
    const { id } = z.object({ id: z.string() }).parse(req.params);
    const query = parse(ListMessagesQuery, req.query);
    return listMessages({
      userId: req.auth!.sub,
      conversationId: id,
      before: query.before,
      after: query.after,
      limit: query.limit,
      cache: deps.cache,
    });
  });

  app.post("/v1/conversations/:id/messages", { preHandler: authenticate }, async (req) => {
    const { id } = z.object({ id: z.string() }).parse(req.params);
    const input = parse(MessageInput, req.body);
    if (input.type === "text" && !input.body.text?.trim()) throw badRequest("Message text is empty");
    const { message, created, members } = await sendMessage({
      userId: req.auth!.sub,
      conversationId: id,
      clientId: input.clientId,
      type: input.type,
      body: input.body as Record<string, unknown>,
      replyTo: input.replyTo ?? null,
    });
    if (created) {
      // Cache invalidation and fan-out are independent; doing them together
      // saves one remote round trip on every send.
      await Promise.all([
        invalidateMessagePageCache(deps.cache, id),
        deps.hub.deliver(members.filter((uid) => uid !== req.auth!.sub), { t: "message.new", message }),
      ]);
      deps.hub.sendToUser(req.auth!.sub, { t: "message.new", message });

      // Mobile clients post messages through REST, not the WebSocket. Push
      // must be sent from this route too, otherwise notifications only worked
      // while the app happened to keep its socket alive.
      const sender = await one<{ display_name: string }>(
        "select display_name from users where id = $1",
        [req.auth!.sub],
      ).catch(() => null);
      const replying = Boolean(message.replyTo);
      void sendPush(members.filter((uid) => uid !== req.auth!.sub), {
        title: sender?.display_name ?? "Veil",
        body: (replying ? "↪ " : "") + messagePreview(message),
        data: {
          kind: "message",
          conversationId: message.conversationId,
          messageId: message.id,
          senderId: req.auth!.sub,
          senderName: sender?.display_name ?? "Veil",
          replyTo: message.replyTo ?? "",
        },
        channel: "messages-v2",
      });
    }
    return { message, created };
  });

  app.post("/v1/conversations/:id/archive", { preHandler: authenticate }, async (req) => {
    const { id } = z.object({ id: z.string() }).parse(req.params);
    const input = z
      .object({ cutoffDays: z.number().int().min(0).max(3650).optional() })
      .parse(req.body ?? {});
    if (!telegramEnabled() && !telegramGatewayEnabled()) throw unavailable("Telegram archival is not configured on this server");
    const member = await one<{ role: string }>(
      "select role from conversation_members where conversation_id = $1 and user_id = $2",
      [id, req.auth!.sub],
    );
    if (!member) throw forbidden("You are not a member of this conversation");
    const result = await archiveConversation(id, { cutoffDays: input.cutoffDays });
    if (result?.archived) await invalidateMessagePageCache(deps.cache, id);
    return { result, stats: await archiveStats(id) };
  });

  app.get("/v1/conversations/:id/archive/stats", { preHandler: authenticate }, async (req) => {
    const { id } = z.object({ id: z.string() }).parse(req.params);
    const ids = await cachedMemberIds(deps.cache, id);
    if (!ids.includes(req.auth!.sub)) throw forbidden("You are not a member of this conversation");
    return {
      ...(await archiveStats(id)),
      telegramConfigured: telegramEnabled() || telegramGatewayEnabled(),
      archiveAfterDays: config.archive.afterDays,
    };
  });

  app.get("/v1/conversations/:id/members", { preHandler: authenticate }, async (req) => {
    const { id } = z.object({ id: z.string() }).parse(req.params);
    const conversation = await getConversation(req.auth!.sub, id);
    return conversation.members;
  });

  app.post("/v1/conversations/:id/typing", { preHandler: authenticate }, async (req) => {
    const { id } = z.object({ id: z.string() }).parse(req.params);
    const ids = await cachedMemberIds(deps.cache, id);
    if (!ids.includes(req.auth!.sub)) throw forbidden("You are not a member of this conversation");
    await deps.hub.deliver(ids.filter((uid) => uid !== req.auth!.sub), {
      t: "typing",
      conversationId: id,
      userId: req.auth!.sub,
      state: "start",
    });
    return { ok: true };
  });

  app.get("/v1/archive/status", { preHandler: authenticate }, async () => {
    const [segments, messages, runs] = await Promise.all([
      one<{ count: string; bytes: string }>("select count(*) as count, coalesce(sum(bytes),0) as bytes from archive_segments"),
      one<{ count: string; bytes: string }>(
        "select count(*) as count, coalesce(sum(bytes),0) as bytes from attachments where telegram_file_id is not null",
      ),
      q("select id, started_at, finished_at, conversations, messages_archived, bytes, error from archive_runs order by id desc limit 5"),
    ]);
    return {
      telegramConfigured: telegramEnabled() || telegramGatewayEnabled(),
      archiveAfterDays: config.archive.afterDays,
      segments: Number(segments?.count ?? 0),
      segmentBytes: Number(segments?.bytes ?? 0),
      archivedAttachments: Number(messages?.count ?? 0),
      archivedAttachmentBytes: Number(messages?.bytes ?? 0),
      recentRuns: runs,
    };
  });
}
