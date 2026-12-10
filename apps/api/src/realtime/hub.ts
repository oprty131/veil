import type { WsServerFrame } from "@veil/protocol";
import type { Cache } from "../cache.js";
import { q } from "../db/index.js";
import { cachedMemberIds } from "../services/conversations.js";
import { isOnline, markOffline, onlineUsers } from "../services/presence.js";
import { callSummary, disconnectCall, callPresenceForUser, peerCallPresence } from "../services/calls.js";
import { sendSfuSignal } from "../services/sfu.js";
import { invalidateMessagePageCache, sendMessage } from "../services/messages.js";
import { randomUUID } from "node:crypto";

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
  private presenceSweep: NodeJS.Timeout;
  private announcedOnline = new Set<string>();
  private disconnectTimers = new Map<string, NodeJS.Timeout>();

  constructor(private cache: Cache) {
    cache.onBus((msg) => this.deliverLocal(msg.userIds, msg.frame));
    this.heartbeat = setInterval(() => this.watchdog(), 30_000);
    this.heartbeat.unref?.();
    // Presence heartbeats have a 60-second TTL. This sweep makes the offline
    // transition happen even when a process dies without closing its socket.
    this.presenceSweep = setInterval(() => void this.sweepPresence(), 15_000);
    this.presenceSweep.unref?.();
  }

  private async sweepPresence(): Promise<void> {
    for (const userId of [...this.announcedOnline]) {
      if (await isOnline(userId)) continue;
      this.announcedOnline.delete(userId);
      await this.presence(userId, false).catch(() => undefined);
    }
  }

  markAnnounced(userId: string, online: boolean): void {
    if (online) this.announcedOnline.add(userId);
    else this.announcedOnline.delete(userId);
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

  /**
   * Publish the account's real joined-call state to every DM peer. Unlike a
   * `call.state` frame, this follows the person across conversations, so the
   * green "In a call" indicator is true even while they are on another DM.
   */
  async notifyCallPresence(userId: string): Promise<void> {
    const [presence, peers] = await Promise.all([
      callPresenceForUser(userId).catch(() => null),
      q<{ user_id: string }>(
        "select distinct m2.user_id from conversation_members m1 " +
          "join conversation_members m2 on m2.conversation_id = m1.conversation_id " +
          "where m1.user_id = $1 and m2.user_id <> $1",
        [userId],
      ).catch(() => []),
    ]);
    if (!presence || !peers.length) return;
    await this.deliver(peers.map((p) => p.user_id), {
      t: "call.presence",
      userId: presence.userId,
      inCall: presence.inCall,
      callId: presence.callId,
      conversationId: presence.conversationId,
      mode: presence.mode,
      status: presence.status,
      version: presence.version,
      updatedAt: presence.updatedAt,
    });
  }

  async sendPeerCallPresence(client: Client): Promise<void> {
    const calls = await peerCallPresence(client.userId).catch(() => []);
    for (const presence of calls) {
      this.sendTo(client, {
        t: "call.presence",
        userId: presence.userId,
        inCall: presence.inCall,
        callId: presence.callId,
        conversationId: presence.conversationId,
        mode: presence.mode,
        status: presence.status,
        version: presence.version,
        updatedAt: presence.updatedAt,
      });
    }
  }

  async onConnect(client: Client): Promise<void> {
    // A reconnect within the grace window cancels the pending leave.
    for (const [key, timer] of this.disconnectTimers) {
      if (key.startsWith(client.userId + ":")) {
        clearTimeout(timer);
        this.disconnectTimers.delete(key);
      }
    }
    // Connecting a socket does not mean the user is active. Background push
    // and refresh sockets connect too; only an explicit foreground presence
    // heartbeat may announce them as online.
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
    // A fresh socket must learn which peers are already in live calls. Without
    // this snapshot a reconnect showed stale/absent "In a call" indicators.
    await this.sendPeerCallPresence(client).catch(() => undefined);
  }

  async onDisconnect(client: Client): Promise<void> {
    this.remove(client.id);
    if (this.socketsFor(client.userId).length > 0) return;
    const stillOnline = await markOffline(client.userId, client.sessionId);
    if (!stillOnline) {
      this.announcedOnline.delete(client.userId);
      await this.presence(client.userId, false);
    }

    // Closing the app used to leave the other side connected to a ghost. Drop
    // the participant after a short reconnect grace, but keep the room dormant
    // so they can intentionally rejoin for a few minutes.
    const calls = await q<{ id: string; conversation_id: string }>(
      "select c.id, c.conversation_id from calls c " +
        "join call_participants cp on cp.call_id = c.id " +
        "where cp.user_id = $1 and cp.state = 'joined' and c.status in ('ringing','active')",
      [client.userId],
    ).catch(() => []);
    for (const call of calls) {
      const key = client.userId + ":" + call.id;
      if (this.disconnectTimers.has(key)) continue;
      const timer = setTimeout(() => {
        this.disconnectTimers.delete(key);
        void (async () => {
          if (this.socketsFor(client.userId).length > 0) return;
          const result = await disconnectCall(call.id, client.userId).catch(() => null);
          if (!result) return;
          // Close the stale media peer too. A dead PeerConnection can keep
          // publishing old tracks for minutes, which made the next call from
          // this account collide with / receive the previous session.
          await sendSfuSignal(call.id, client.userId, { type: "leave" }, 2_000).catch(() => undefined);
          await this.notifyCallPresence(client.userId).catch(() => undefined);
          const updated = result.call;
          const ids = await cachedMemberIds(this.cache, call.conversation_id).catch(() => []);
          if (ids.length) await this.deliver(ids, { t: "call.state", call: updated }).catch(() => {});
          if (updated.status === "ended") {
            try {
              const sent = await sendMessage({
                userId: client.userId,
                conversationId: call.conversation_id,
                clientId: randomUUID(),
                type: "call",
                body: { text: callSummary(updated), callId: call.id },
              });
              if (sent.created) {
                await invalidateMessagePageCache(this.cache, call.conversation_id);
                await this.deliver(sent.members, { t: "message.new", message: sent.message });
              }
            } catch { /* the ended state is still authoritative */ }
          }
        })();
      }, 20_000);
      timer.unref?.();
      this.disconnectTimers.set(key, timer);
    }
  }

  async isOnline(userId: string): Promise<boolean> {
    return this.online(userId) || (await isOnline(userId));
  }

  close(): void {
    clearInterval(this.heartbeat);
    clearInterval(this.presenceSweep);
    for (const timer of this.disconnectTimers.values()) clearTimeout(timer);
    this.disconnectTimers.clear();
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
