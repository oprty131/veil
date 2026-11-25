import type { ConversationDto, CreateConversationInput, UserDto } from "@veil/protocol";
import type { Cache } from "../cache.js";
import { one, q, tx } from "../db/index.js";
import { badRequest, forbidden, notFound } from "../errors.js";
import { loadAttachments, mapMessage, type MessageRow } from "./messages.js";

type ConvRow = {
  id: string;
  kind: "direct" | "group";
  title: string | null;
  avatar_url: string | null;
  created_at: Date;
  retention_days: number | null;
  last_message_seq: string | null;
  last_message_at: Date | null;
  last_read_seq: string;
  muted_until: Date | null;
  unread: string;
  member_count: string;
};

function mapConvBase(row: ConvRow, members: UserDto[], lastMessage: ConversationDto["lastMessage"]): ConversationDto {
  return {
    id: row.id,
    kind: row.kind,
    title: row.title,
    avatarUrl: row.avatar_url,
    members,
    lastMessage,
    unreadCount: Number(row.unread),
    lastReadSeq: String(row.last_read_seq),
    latestSeq: String(row.last_message_seq ?? "0"),
    mutedUntil: row.muted_until ? new Date(row.muted_until).toISOString() : null,
    retentionDays: row.retention_days,
    createdAt: new Date(row.created_at).toISOString(),
  };
}

async function membersFor(conversationIds: string[]): Promise<Map<string, UserDto[]>> {
  const map = new Map<string, UserDto[]>();
  if (!conversationIds.length) return map;
  const rows = await q<{
    conversation_id: string;
    id: string;
    username: string;
    display_name: string;
    avatar_url: string | null;
    last_seen_at: Date | null;
  }>(
    "select cm.conversation_id, u.id, u.username, u.display_name, u.avatar_url, u.last_seen_at " +
      "from conversation_members cm join users u on u.id = cm.user_id where cm.conversation_id = any($1::uuid[])",
    [conversationIds],
  );
  for (const row of rows) {
    const list = map.get(row.conversation_id) ?? [];
    list.push({
      id: row.id,
      username: row.username,
      displayName: row.display_name,
      avatarUrl: row.avatar_url,
      lastSeenAt: row.last_seen_at ? new Date(row.last_seen_at).toISOString() : null,
    });
    map.set(row.conversation_id, list);
  }
  return map;
}

async function lastMessagesFor(seqs: string[]): Promise<Map<string, MessageRow>> {
  if (!seqs.length) return new Map();
  const rows = await q<MessageRow>("select * from messages where seq = any($1::bigint[])", [seqs]);
  return new Map(rows.map((r) => [String(r.seq), r]));
}

export async function listConversations(userId: string): Promise<ConversationDto[]> {
  const rows = await q<ConvRow>(
    "select c.id, c.kind, c.title, c.avatar_url, c.created_at, c.retention_days, c.last_message_seq, c.last_message_at, " +
      "cm.last_read_seq, cm.muted_until, " +
      "(select count(*) from messages m where m.conversation_id = c.id and m.seq > cm.last_read_seq " +
      " and m.sender_id is distinct from $1 and m.deleted_at is null) as unread, " +
      "(select count(*) from conversation_members x where x.conversation_id = c.id) as member_count " +
      "from conversation_members cm join conversations c on c.id = cm.conversation_id " +
      "where cm.user_id = $1 order by coalesce(c.last_message_at, c.created_at) desc limit 200",
    [userId],
  );
  if (!rows.length) return [];
  const [members, last] = await Promise.all([
    membersFor(rows.map((r) => r.id)),
    lastMessagesFor(rows.map((r) => r.last_message_seq).filter((v): v is string => Boolean(v))),
  ]);
  const lastIds = [...last.values()].map((m) => m.id);
  const attachments = await loadAttachments(lastIds);
  return rows.map((row) => {
    const rowLast = row.last_message_seq ? last.get(String(row.last_message_seq)) : undefined;
    return mapConvBase(
      row,
      members.get(row.id) ?? [],
      rowLast ? mapMessage(rowLast, attachments.get(rowLast.id) ?? []) : null,
    );
  });
}

export async function getConversation(userId: string, conversationId: string): Promise<ConversationDto> {
  const row = await q<ConvRow>(
    "select c.id, c.kind, c.title, c.avatar_url, c.created_at, c.retention_days, c.last_message_seq, c.last_message_at, " +
      "cm.last_read_seq, cm.muted_until, " +
      "(select count(*) from messages m where m.conversation_id = c.id and m.seq > cm.last_read_seq " +
      " and m.sender_id is distinct from $1 and m.deleted_at is null) as unread, " +
      "(select count(*) from conversation_members x where x.conversation_id = c.id) as member_count " +
      "from conversation_members cm join conversations c on c.id = cm.conversation_id " +
      "where cm.user_id = $1 and c.id = $2",
    [userId, conversationId],
  );
  const conv = row[0];
  if (!conv) throw notFound("Conversation not found");
  const members = await membersFor([conversationId]);
  const last = conv.last_message_seq ? await lastMessagesFor([String(conv.last_message_seq)]) : new Map();
  const rowLast = last.get(String(conv.last_message_seq));
  const attachments = rowLast ? await loadAttachments([rowLast.id]) : new Map();
  return mapConvBase(
    conv,
    members.get(conversationId) ?? [],
    rowLast ? mapMessage(rowLast, attachments.get(rowLast.id) ?? []) : null,
  );
}

export async function cachedMemberIds(cache: Cache, conversationId: string): Promise<string[]> {
  const key = "members:" + conversationId;
  const cached = await cache.get<string[]>(key).catch(() => null);
  if (cached?.length) return cached;
  const ids = await memberIds(conversationId);
  await cache.set(key, ids, 60).catch(() => undefined);
  return ids;
}

export async function invalidateMembers(cache: Cache, conversationId: string): Promise<void> {
  await cache.del("members:" + conversationId).catch(() => undefined);
}

export async function searchUsers(userId: string, term: string, limit = 20): Promise<UserDto[]> {
  const cleaned = term.trim().toLowerCase();
  if (!cleaned) return [];
  const rows = await q<{
    id: string;
    username: string;
    display_name: string;
    avatar_url: string | null;
    last_seen_at: Date | null;
  }>(
    "select id, username, display_name, avatar_url, last_seen_at from users " +
      "where id <> $1 and (handle like $2 or lower(display_name) like $2) order by handle asc limit $3",
    [userId, cleaned + "%", limit],
  );
  return rows.map((r) => ({
    id: r.id,
    username: r.username,
    displayName: r.display_name,
    avatarUrl: r.avatar_url,
    lastSeenAt: r.last_seen_at ? new Date(r.last_seen_at).toISOString() : null,
  }));
}

export async function memberIds(conversationId: string): Promise<string[]> {
  const rows = await q<{ user_id: string }>("select user_id from conversation_members where conversation_id = $1", [
    conversationId,
  ]);
  return rows.map((r) => r.user_id);
}

export async function memberIdsForConversations(conversationIds: string[]): Promise<string[]> {
  if (!conversationIds.length) return [];
  const rows = await q<{ user_id: string }>(
    "select distinct user_id from conversation_members where conversation_id = any($1::uuid[])",
    [conversationIds],
  );
  return rows.map((r) => r.user_id);
}

export async function conversationsForUser(userId: string): Promise<string[]> {
  const rows = await q<{ conversation_id: string }>(
    "select conversation_id from conversation_members where user_id = $1",
    [userId],
  );
  return rows.map((r) => r.conversation_id);
}

export async function createConversation(userId: string, input: CreateConversationInput): Promise<ConversationDto> {
  const uniqueMembers = [...new Set([userId, ...input.memberIds])];
  if (input.kind === "direct" && uniqueMembers.length !== 2) {
    throw badRequest("Direct conversations need exactly two members");
  }
  if (input.kind === "group" && uniqueMembers.length < 2) {
    throw badRequest("Group conversations need at least two members");
  }
  const users = await q<{ id: string }>("select id from users where id = any($1::uuid[])", [uniqueMembers]);
  if (users.length !== uniqueMembers.length) throw badRequest("One or more members do not exist");

  if (input.kind === "direct") {
    const directKey = [...uniqueMembers].sort().join(":");
    const existing = await one<{ id: string }>("select id from conversations where direct_key = $1", [directKey]);
    if (existing) return getConversation(userId, existing.id);
  }

  const conversationId = await tx(async (t) => {
    const conv = await t.one<{ id: string }>(
      "insert into conversations (kind, title, created_by, direct_key, retention_days) values ($1,$2,$3,$4,$5) returning id",
      [
        input.kind,
        input.kind === "group" ? (input.title ?? "New group") : null,
        userId,
        input.kind === "direct" ? [...uniqueMembers].sort().join(":") : null,
        input.retentionDays ?? null,
      ],
    );
    if (!conv) throw new Error("failed to create conversation");
    for (const memberId of uniqueMembers) {
      await t.exec(
        "insert into conversation_members (conversation_id, user_id, role) values ($1,$2,$3)",
        [conv.id, memberId, memberId === userId ? "owner" : "member"],
      );
    }
    return conv.id;
  });
  return getConversation(userId, conversationId);
}

export async function addMembers(userId: string, conversationId: string, ids: string[]): Promise<ConversationDto> {
  const me = await one<{ role: string }>(
    "select role from conversation_members where conversation_id = $1 and user_id = $2",
    [conversationId, userId],
  );
  if (!me) throw forbidden("You are not a member of this conversation");
  if (me.role === "member") throw forbidden("Only owners or admins can add members");
  const users = await q<{ id: string }>("select id from users where id = any($1::uuid[])", [ids]);
  if (users.length !== ids.length) throw badRequest("One or more users do not exist");
  for (const id of ids) {
    await q(
      "insert into conversation_members (conversation_id, user_id) values ($1,$2) on conflict do nothing",
      [conversationId, id],
    );
  }
  return getConversation(userId, conversationId);
}

export async function leaveConversation(userId: string, conversationId: string): Promise<void> {
  await q("delete from conversation_members where conversation_id = $1 and user_id = $2", [conversationId, userId]);
}

export async function setMuted(userId: string, conversationId: string, mutedUntil: string | null): Promise<void> {
  await q("update conversation_members set muted_until = $1 where conversation_id = $2 and user_id = $3", [
    mutedUntil,
    conversationId,
    userId,
  ]);
}
