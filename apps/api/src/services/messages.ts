import type { AttachmentDto, MessageDto } from "@veil/protocol";
import type { Cache } from "../cache.js";
import { one, q, type Tx } from "../db/index.js";
import { badRequest, forbidden, notFound } from "../errors.js";
import { hydrateArchived } from "./archive.js";
import { signedMediaUrl } from "./signedMedia.js";

export type MessageRow = {
  seq: string;
  id: string;
  conversation_id: string;
  sender_id: string | null;
  client_id: string | null;
  type: MessageDto["type"];
  body: Record<string, unknown>;
  reply_to: string | null;
  created_at: Date;
  edited_at: Date | null;
  deleted_at: Date | null;
  archived_at: Date | null;
  archive_segment_id: string | null;
};

export type AttachmentRow = {
  id: string;
  message_id: string | null;
  kind: AttachmentDto["kind"];
  filename: string;
  mime: string;
  bytes: string;
  width: number | null;
  height: number | null;
  duration_ms: number | null;
  sha256: string | null;
  storage?: string;
  storage_key?: string;
  archive_segment_id?: string | null;
};

const iso = (value: Date | string | null | undefined): string | null =>
  value ? new Date(value).toISOString() : null;

export function mapAttachment(row: AttachmentRow): AttachmentDto {
  return {
    id: row.id,
    kind: row.kind,
    filename: row.filename,
    mime: row.mime,
    bytes: Number(row.bytes),
    width: row.width,
    height: row.height,
    durationMs: row.duration_ms,
    url: (row.storage === "b2" || row.storage === "telegram") && row.storage_key
      ? signedMediaUrl({
          id: row.id,
          storageKey: row.storage_key,
          mime: row.mime,
          filename: row.filename,
          kind: row.kind,
          bytes: Number(row.bytes),
        })
      : "/v1/media/" + row.id,
    sha256: row.sha256,
  };
}

export function mapMessage(row: MessageRow, attachments: AttachmentDto[] = []): MessageDto {
  return {
    id: row.id,
    seq: String(row.seq),
    conversationId: row.conversation_id,
    senderId: row.sender_id,
    clientId: row.client_id,
    type: row.type,
    body: (row.body ?? {}) as MessageDto["body"],
    attachments,
    replyTo: row.reply_to,
    createdAt: new Date(row.created_at).toISOString(),
    editedAt: iso(row.edited_at),
    deletedAt: iso(row.deleted_at),
    archived: Boolean(row.archived_at),
  };
}

export async function loadAttachments(messageIds: string[]): Promise<Map<string, AttachmentDto[]>> {
  const map = new Map<string, AttachmentDto[]>();
  if (!messageIds.length) return map;
  const rows = await q<AttachmentRow>(
    "select id, message_id, kind, filename, mime, bytes, width, height, duration_ms, sha256, storage, storage_key from attachments where message_id = any($1::uuid[]) order by created_at asc",
    [messageIds],
  );
  for (const row of rows) {
    if (!row.message_id) continue;
    const list = map.get(row.message_id) ?? [];
    list.push(mapAttachment(row));
    map.set(row.message_id, list);
  }
  return map;
}

export async function assertMember(userId: string, conversationId: string, t: Tx | null = null): Promise<void> {
  const run = t ?? { one };
  const row = await run.one<{ user_id: string }>(
    "select user_id from conversation_members where conversation_id = $1 and user_id = $2",
    [conversationId, userId],
  );
  if (!row) throw forbidden("You are not a member of this conversation");
}

export type SendArgs = {
  userId: string;
  conversationId: string;
  clientId: string;
  type: MessageDto["type"];
  body: Record<string, unknown>;
  replyTo?: string | null;
};

export async function sendMessage(args: SendArgs): Promise<{ message: MessageDto; created: boolean }> {
  await assertMember(args.userId, args.conversationId);

  const existing = await one<MessageRow>(
    "select * from messages where conversation_id = $1 and sender_id = $2 and client_id = $3",
    [args.conversationId, args.userId, args.clientId],
  );
  if (existing) {
    const atts = await loadAttachments([existing.id]);
    return { message: mapMessage(existing, atts.get(existing.id) ?? []), created: false };
  }

  const attachmentIds = Array.isArray(args.body.attachmentIds)
    ? (args.body.attachmentIds as string[]).filter((v) => typeof v === "string")
    : [];
  if (attachmentIds.length) {
    const owned = await q<{ id: string }>(
      "select id from attachments where id = any($1::uuid[]) and uploader_id = $2 and message_id is null",
      [attachmentIds, args.userId],
    );
    if (owned.length !== attachmentIds.length) throw badRequest("One or more attachments are invalid or already used");
  }
  if (args.replyTo) {
    const replied = await one<{ id: string }>(
      "select id from messages where id = $1 and conversation_id = $2",
      [args.replyTo, args.conversationId],
    );
    if (!replied) throw badRequest("replyTo message is not in this conversation");
  }

  const inserted = await one<MessageRow>(
    "insert into messages (conversation_id, sender_id, client_id, type, body, reply_to) " +
      "values ($1,$2,$3,$4,$5::jsonb,$6) returning *",
    [args.conversationId, args.userId, args.clientId, args.type, JSON.stringify(args.body), args.replyTo ?? null],
  );
  if (!inserted) throw new Error("failed to insert message");

  if (attachmentIds.length) {
    await q("update attachments set message_id = $1 where id = any($2::uuid[]) and uploader_id = $3", [
      inserted.id,
      attachmentIds,
      args.userId,
    ]);
  }
  await q("update conversations set last_message_seq = $1, last_message_at = $2 where id = $3", [
    inserted.seq,
    inserted.created_at,
    args.conversationId,
  ]);
  // Sender has implicitly read their own message.
  await q("update conversation_members set last_read_seq = greatest(last_read_seq, $1) where conversation_id = $2 and user_id = $3", [
    inserted.seq,
    args.conversationId,
    args.userId,
  ]);

  const atts = await loadAttachments([inserted.id]);
  return { message: mapMessage(inserted, atts.get(inserted.id) ?? []), created: true };
}

export type ListArgs = {
  userId: string;
  conversationId: string;
  before?: string;
  after?: string;
  limit: number;
  cache?: Cache;
};

const MESSAGE_PAGE_CACHE_TTL_SEC = 60;
const MESSAGE_VERSION_TTL_SEC = 365 * 24 * 60 * 60;

export async function invalidateMessagePageCache(cache: Cache, conversationId: string): Promise<void> {
  if (!cache.distributed) return;
  await cache.incr("messages:version:" + conversationId, MESSAGE_VERSION_TTL_SEC).catch(() => undefined);
}

export async function listMessages(args: ListArgs): Promise<{ messages: MessageDto[]; hasMore: boolean }> {
  await assertMember(args.userId, args.conversationId);
  const limit = args.limit;
  const cache = args.cache?.distributed ? args.cache : null;
  let cacheKey: string | null = null;
  if (cache) {
    try {
      const version = (await cache.get<number>("messages:version:" + args.conversationId)) ?? 0;
      cacheKey = "messages:page:" + args.conversationId + ":" + version + ":" +
        (args.before ?? "latest") + ":" + (args.after ?? "") + ":" + limit;
      const cached = await cache.get<{ messages: MessageDto[]; hasMore: boolean }>(cacheKey);
      if (cached && Array.isArray(cached.messages) && typeof cached.hasMore === "boolean") return cached;
    } catch {
      cacheKey = null;
    }
  }
  let rows: MessageRow[];
  if (args.after) {
    rows = await q<MessageRow>(
      "select * from messages where conversation_id = $1 and seq > $2 order by seq asc limit $3",
      [args.conversationId, args.after, limit + 1],
    );
  } else {
    const before = args.before ?? "9223372036854775807";
    rows = await q<MessageRow>(
      "select * from messages where conversation_id = $1 and seq < $2 order by seq desc limit $3",
      [args.conversationId, before, limit + 1],
    );
    rows.reverse();
  }
  const hasMore = rows.length > limit;
  if (hasMore) rows = args.after ? rows.slice(0, limit) : rows.slice(rows.length - limit);

  if (rows.some((r) => r.archived_at)) rows = await hydrateArchived(rows);
  const atts = await loadAttachments(rows.map((r) => r.id));
  const result = { messages: rows.map((r) => mapMessage(r, atts.get(r.id) ?? [])), hasMore };
  if (cache && cacheKey) await cache.set(cacheKey, result, MESSAGE_PAGE_CACHE_TTL_SEC).catch(() => undefined);
  return result;
}

export async function getMessageById(userId: string, messageId: string): Promise<MessageDto> {
  const row = await one<MessageRow>("select * from messages where id = $1", [messageId]);
  if (!row) throw notFound("Message not found");
  await assertMember(userId, row.conversation_id);
  if (row.archived_at) {
    const [hydrated] = await hydrateArchived([row]);
    if (hydrated) row.body = hydrated.body;
  }
  const atts = await loadAttachments([row.id]);
  return mapMessage(row, atts.get(row.id) ?? []);
}

export async function markRead(userId: string, conversationId: string, upToSeq: string): Promise<void> {
  await assertMember(userId, conversationId);
  await q(
    "update conversation_members set last_read_seq = greatest(last_read_seq, $1), last_delivered_seq = greatest(last_delivered_seq, $1) where conversation_id = $2 and user_id = $3",
    [upToSeq, conversationId, userId],
  );
}

export async function markDelivered(userId: string, conversationId: string, upToSeq: string): Promise<void> {
  await q(
    "update conversation_members set last_delivered_seq = greatest(last_delivered_seq, $1) where conversation_id = $2 and user_id = $3",
    [upToSeq, conversationId, userId],
  );
}

export async function editMessage(userId: string, messageId: string, text: string): Promise<MessageDto> {
  const row = await one<MessageRow>("select * from messages where id = $1", [messageId]);
  if (!row) throw notFound("Message not found");
  if (row.sender_id !== userId) throw forbidden("Only the sender can edit a message");
  if (row.deleted_at) throw badRequest("Message was deleted");
  const body = { ...(row.body as Record<string, unknown>), text };
  const updated = await one<MessageRow>("update messages set body = $1::jsonb, edited_at = now() where id = $2 returning *", [
    JSON.stringify(body),
    messageId,
  ]);
  const atts = await loadAttachments([messageId]);
  return mapMessage(updated!, atts.get(messageId) ?? []);
}

export async function deleteMessage(userId: string, messageId: string): Promise<MessageDto> {
  const row = await one<MessageRow>("select * from messages where id = $1", [messageId]);
  if (!row) throw notFound("Message not found");
  if (row.sender_id !== userId) throw forbidden("Only the sender can delete a message");
  const updated = await one<MessageRow>(
    "update messages set deleted_at = now(), body = '{}'::jsonb where id = $1 returning *",
    [messageId],
  );
  return mapMessage(updated!);
}
