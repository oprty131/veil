import type { ConversationDto, CreateConversationInput, UserDto } from "@veil/protocol";
import type { Cache } from "../cache.js";
import { one, q } from "../db/index.js";
import { badRequest, forbidden, notFound } from "../errors.js";
import { toPublicUser } from "../auth/service.js";
import { mapAttachment, mapMessage, type AttachmentRow, type MessageRow } from "./messages.js";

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
  peer_last_read_seq: string;
  peer_last_delivered_seq: string;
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
    peerLastReadSeq: String(row.peer_last_read_seq ?? "0"),
    peerLastDeliveredSeq: String(row.peer_last_delivered_seq ?? "0"),
    latestSeq: String(row.last_message_seq ?? "0"),
    mutedUntil: row.muted_until ? new Date(row.muted_until).toISOString() : null,
    retentionDays: row.retention_days,
    createdAt: new Date(row.created_at).toISOString(),
  };
}

type ConvJsonRow = ConvRow & {
  members: Array<{
    id: string;
    username: string;
    display_name: string;
    avatar_url: string | null;
    last_seen_at: Date | null;
  }> | null;
  last_message: MessageRow | null;
  last_attachments: AttachmentRow[] | null;
};

const CONVERSATION_COLUMNS =
  "c.id, c.kind, c.title, c.avatar_url, c.created_at, c.retention_days, c.last_message_seq, c.last_message_at, " +
  "cm.last_read_seq, cm.muted_until, " +
  "coalesce((select max(other.last_read_seq) from conversation_members other " +
  " where other.conversation_id = c.id and other.user_id <> $1), 0)::bigint as peer_last_read_seq, " +
  "coalesce((select max(other.last_delivered_seq) from conversation_members other " +
  " where other.conversation_id = c.id and other.user_id <> $1), 0)::bigint as peer_last_delivered_seq, " +
  "(select count(*) from messages m where m.conversation_id = c.id and m.seq > cm.last_read_seq " +
  " and m.sender_id is distinct from $1 and m.deleted_at is null) as unread, " +
  "0::bigint as member_count, " +
  "coalesce((" +
  "  select json_agg(json_build_object(" +
  "    'id', u.id, 'username', u.username, 'display_name', u.display_name," +
  "    'avatar_url', u.avatar_url, 'last_seen_at', u.last_seen_at" +
  "  ) order by u.username)" +
  "  from conversation_members m join users u on u.id = m.user_id" +
  "  where m.conversation_id = c.id" +
  "), '[]'::json) as members, " +
  "(select row_to_json(m) from messages m where m.seq = c.last_message_seq) as last_message, " +
  "coalesce((" +
  "  select json_agg(json_build_object(" +
  "    'id', a.id, 'message_id', a.message_id, 'kind', a.kind, 'filename', a.filename," +
  "    'mime', a.mime, 'bytes', a.bytes, 'width', a.width, 'height', a.height," +
  "    'duration_ms', a.duration_ms, 'sha256', a.sha256, 'storage', a.storage, 'storage_key', a.storage_key" +
  "  ) order by a.created_at)" +
  "  from attachments a" +
  "  where a.message_id = (select m.id from messages m where m.seq = c.last_message_seq)" +
  "), '[]'::json) as last_attachments ";

function conversationDto(row: ConvJsonRow): ConversationDto {
  const members = (row.members ?? []).map((member) => ({
    ...toPublicUser(member),
    lastSeenAt: member.last_seen_at ? new Date(member.last_seen_at).toISOString() : null,
  }));
  return mapConvBase(
    row,
    members,
    row.last_message ? mapMessage(row.last_message, (row.last_attachments ?? []).map(mapAttachment)) : null,
  );
}

export async function listConversations(userId: string): Promise<ConversationDto[]> {
  // One round trip for the rail: conversations, members, the last message and
  // its attachments. The database is remote in this deployment, so the old
  // three-step fetch added roughly half a second to every list refresh.
  const rows = await q<ConvJsonRow>(
    "select " + CONVERSATION_COLUMNS +
      "from conversation_members cm join conversations c on c.id = cm.conversation_id " +
      "where cm.user_id = $1 order by coalesce(c.last_message_at, c.created_at) desc limit 200",
    [userId],
  );
  return rows.map(conversationDto);
}

export async function getConversation(userId: string, conversationId: string): Promise<ConversationDto> {
  const rows = await q<ConvJsonRow>(
    "select " + CONVERSATION_COLUMNS +
      "from conversation_members cm join conversations c on c.id = cm.conversation_id " +
      "where cm.user_id = $1 and c.id = $2",
    [userId, conversationId],
  );
  const row = rows[0];
  if (!row) throw notFound("Conversation not found");
  return conversationDto(row);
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
    ...toPublicUser(r),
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

  const directKey = input.kind === "direct" ? [...uniqueMembers].sort().join(":") : null;
  // Insert the conversation and every member in one statement. For direct
  // chats the unique direct_key makes this idempotent; an existing chat is
  // returned instead of creating a duplicate.
  const row = await one<{ id: string }>(
    "with conversation as (" +
      "  insert into conversations (kind, title, created_by, direct_key, retention_days)" +
      "  values ($1,$2,$3,$4,$5)" +
      "  on conflict (direct_key) do update set updated_at = conversations.updated_at" +
      "  returning id" +
      "), members as (" +
      "  insert into conversation_members (conversation_id, user_id, role)" +
      "  select conversation.id, member, case when member = $6 then 'owner' else 'member' end" +
      "  from conversation, unnest($7::uuid[]) as member" +
      "  on conflict do nothing" +
      ") select id from conversation",
    [
      input.kind,
      input.kind === "group" ? (input.title ?? "New group") : null,
      userId,
      directKey,
      input.retentionDays ?? null,
      userId,
      uniqueMembers,
    ],
  );
  if (!row) throw new Error("failed to create conversation");
  return getConversation(userId, row.id);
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
