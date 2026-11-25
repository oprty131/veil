import { q } from "../db/index.js";

export type ChannelInfo = {
  id: string;
  name: string;
  topic: string | null;
  position: number;
  conversationId: string;
  unreadCount: number;
};

export type ServerInfo = {
  id: string;
  name: string;
  slug: string;
  iconUrl: string | null;
  isDefault: boolean;
  channels: ChannelInfo[];
};

/** Make sure the account is in the default Veil server and its channel conversations. */
export async function ensureDefaultMembership(userId: string): Promise<void> {
  const rows = await q<{ id: string }>("select id from servers where is_default = true order by created_at limit 1");
  const server = rows[0];
  if (!server) return;
  await q("insert into server_members (server_id, user_id, role) values ($1,$2,$3) on conflict do nothing", [
    server.id,
    userId,
    "member",
  ]);
  // New members should not land on a wall of unread badges for history that
  // predates them. Start their read cursor at the current high-water mark;
  // older messages remain scrollable, but only new activity counts as unread.
  await q(
    "insert into conversation_members (conversation_id, user_id, role, last_read_seq) " +
      "select ch.conversation_id, $2, $3, " +
      "coalesce((select max(msg.seq) from messages msg where msg.conversation_id = ch.conversation_id), 0) " +
      "from channels ch where ch.server_id = $1 " +
      "on conflict do nothing",
    [server.id, userId, "member"],
  );
}

/** Servers the user belongs to, with channels and unread counts. Joins the default server on demand. */
export async function listServers(userId: string): Promise<ServerInfo[]> {
  await ensureDefaultMembership(userId);
  const servers = await q<Omit<ServerInfo, "channels">>(
    "select s.id, s.name, s.slug, s.icon_url as \"iconUrl\", s.is_default as \"isDefault\" " +
      "from servers s join server_members m on m.server_id = s.id and m.user_id = $1 " +
      "order by s.is_default desc, s.created_at asc",
    [userId],
  );
  const result: ServerInfo[] = [];
  for (const server of servers) {
    const channels = await q<ChannelInfo>(
      "select ch.id, ch.name, ch.topic, ch.position, ch.conversation_id as \"conversationId\", " +
        "coalesce((select count(*) from messages msg " +
        "where msg.conversation_id = ch.conversation_id " +
        "and msg.seq > coalesce(cm.last_read_seq, 0) " +
        "and msg.sender_id is distinct from $2 and msg.deleted_at is null), 0)::int as \"unreadCount\" " +
        "from channels ch left join conversation_members cm " +
        "on cm.conversation_id = ch.conversation_id and cm.user_id = $2 " +
        "where ch.server_id = $1 order by ch.position, ch.name",
      [server.id, userId],
    );
    result.push({ ...server, channels });
  }
  return result;
}