import type { FastifyInstance } from "fastify";
import { z } from "zod";
import type { Cache } from "../cache.js";
import { q } from "../db/index.js";
import { makeAuthenticate } from "../http/auth.js";
import { listServers } from "../services/servers.js";

export function registerServerRoutes(app: FastifyInstance, deps: { cache: Cache }): void {
  const authenticate = makeAuthenticate({ cache: deps.cache });

  app.get("/v1/servers", { preHandler: authenticate }, async (req) => listServers(req.auth!.sub));

  app.get("/v1/search", { preHandler: authenticate }, async (req) => {
    const { q: term } = z
      .object({ q: z.string().trim().min(2).max(80) })
      .parse(req.query);
    const hits = await q<{
      id: string;
      conversationId: string;
      seq: string;
      type: string;
      text: string;
      createdAt: string;
      senderName: string | null;
      title: string | null;
      kind: string;
      channelName: string | null;
      serverName: string | null;
    }>(
      "select m.id, m.conversation_id as \"conversationId\", m.seq::text as seq, m.type, " +
        "coalesce(m.body->>'text','') as text, m.created_at as \"createdAt\", " +
        "u.display_name as \"senderName\", c.title, c.kind, ch.name as \"channelName\", s.name as \"serverName\" " +
        "from messages m " +
        "join conversation_members cm on cm.conversation_id = m.conversation_id and cm.user_id = $1 " +
        "join conversations c on c.id = m.conversation_id " +
        "left join users u on u.id = m.sender_id " +
        "left join channels ch on ch.conversation_id = m.conversation_id " +
        "left join servers s on s.id = ch.server_id " +
        "where m.deleted_at is null and m.archived_at is null " +
        "and coalesce(m.body->>'text','') ilike $2 " +
        "order by m.seq desc limit 25",
      [req.auth!.sub, "%" + term + "%"],
    );
    return hits;
  });
}