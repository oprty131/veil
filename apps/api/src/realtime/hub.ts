import type { WsServerFrame } from "@veil/protocol";
import type { Cache } from "../cache.js";
import { q } from "../db/index.js";
import { cachedMemberIds } from "../services/conversations.js";
import { isOnline, markOnline, markOffline, onlineUsers } from "../services/presence.js";

export interface SocketLike {
  readyState: number;
  send(data: string): void;
  close(code?: number, reason?: string): void;
}

export type Client = {
  id: string;
  userId: string;
  sessionId: string;
  socket: SocketLike;
  connectedAt: number;
};

const OPEN = 1;

export class Hub {
  private byUser = new Map<string, Set<Client>>();
  private byId = new Map<string, Client>();
  private heartbeat: NodeJS.Timeout;

  constructor(private cache: Cache) {
    cache.onBus((msg) => this.deliverLocal(msg.userIds, msg.frame));
    this.heartbeat = setInterval(() => this.watchdog(), 30_000);
    this.heartbeat.unref?.();
  }

  add(client: Client): void {
    this.byId.set(client.id, client);
    const set = this.byUser.get(client.userId) ?? new Set<Client>();
    set.add(client);
    this.byUser.set(client.userId, set);
  }

  remove(clientId: string): Client | null {
    const client = this.byId.get(clientId);
    if (!client) return null;
    this.byId.delete(clientId);
    const set = this.byUser.get(client.userId);
    set?.delete(client);
    if (set && set.size === 0) this.byUser.delete(client.userId);
    return client;
  }

  socketsFor(userId: string): Client[] {
    return [...(this.byUser.get(userId) ?? [])];
  }

  online(userId: string): boolean {
    return (this.byUser.get(userId)?.size ?? 0) > 0;
  }

  sendTo(client: Client, frame: WsServerFrame): void {
    if (client.socket.readyState !== OPEN) return;
    try {
      client.socket.send(JSON.stringify(frame));
    } catch {
      /* socket is going away */
    }
  }

  sendToUser(userId: string, frame: WsServerFrame): void {
    for (const client of this.socketsFor(userId)) this.sendTo(client, frame);
  }

  deliverLocal(userIds: string[], frame: WsServerFrame): void {
    const seen = new Set<string>();
    for (const userId of userIds) {
      if (seen.has(userId)) continue;
      seen.add(userId);
      for (const client of this.socketsFor(userId)) this.sendTo(client, frame);
    }
  }

  async deliver(userIds: string[], frame: WsServerFrame): Promise<void> {
    const unique = [...new Set(userIds)];
    if (!unique.length) return;
    try {
      await this.cache.publish({ userIds: unique, frame });
    } catch (err) {
      console.error("[hub] publish failed, delivering locally", (err as Error).message);
      this.deliverLocal(unique, frame);
    }
  }

  async broadcastToConversation(conversationId: string, frame: WsServerFrame, excludeUserId?: string): Promise<void> {
    const ids = await cachedMemberIds(this.cache, conversationId);
    await this.deliver(excludeUserId ? ids.filter((id) => id !== excludeUserId) : ids, frame);
  }

  async presence(userId: string, online: boolean): Promise<void> {
    const peers = await q<{ user_id: string }>(
      "select distinct m2.user_id from conversation_members m1 " +
        "join conversation_members m2 on m2.conversation_id = m1.conversation_id " +
        "where m1.user_id = $1 and m2.user_id <> $1",
      [userId],
    );
    await this.deliver(
      peers.map((p) => p.user_id),
      { t: "presence", userId, online, lastSeenAt: online ? null : new Date().toISOString() },
    );
  }

  async onConnect(client: Client): Promise<void> {
    await markOnline(client.userId, client.sessionId);
    await this.presence(client.userId, true);
    const peers = await q<{ user_id: string }>(
      "select distinct m2.user_id from conversation_members m1 " +
        "join conversation_members m2 on m2.conversation_id = m1.conversation_id " +
        "where m1.user_id = $1 and m2.user_id <> $1",
      [client.userId],
    );
    const ids = peers.map((p) => p.user_id);
    const online = await onlineUsers(ids);
    for (const peerId of online) {
      this.sendTo(client, { t: "presence", userId: peerId, online: true, lastSeenAt: null });
    }
  }

  async onDisconnect(client: Client): Promise<void> {
    this.remove(client.id);
    if (this.socketsFor(client.userId).length > 0) return;
    await markOffline(client.userId);
    await this.presence(client.userId, false);
  }

  async isOnline(userId: string): Promise<boolean> {
    return this.online(userId) || (await isOnline(userId));
  }

  close(): void {
    clearInterval(this.heartbeat);
    for (const client of this.byId.values()) client.socket.close(1001, "server shutting down");
    this.byId.clear();
    this.byUser.clear();
  }

  private watchdog(): void {
    for (const client of this.byId.values()) {
      if (client.socket.readyState !== OPEN) {
        void this.onDisconnect(client);
      }
    }
  }
}
