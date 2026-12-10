import { randomUUID } from "node:crypto";
import type { FastifyInstance } from "fastify";
import { WsClientFrame, type MessageDto } from "@veil/protocol";
import type { Cache } from "../cache.js";
import { one } from "../db/index.js";
import { verifyAccessToken } from "../auth/tokens.js";
import { badRequest, tooMany } from "../errors.js";
import { acceptCall, callRouting, callSummary, endCall, rejectCall, startCall } from "../services/calls.js";
import { cachedMemberIds, memberIds } from "../services/conversations.js";
import { invalidateMessagePageCache, markDelivered, markRead, sendMessage } from "../services/messages.js";
import { sendSfuSignal } from "../services/sfu.js";
import { sendPush } from "../services/push.js";
import { isOnline, markOffline, markOnline } from "../services/presence.js";
import { Hub, type Client } from "./hub.js";

type Deps = { cache: Cache; hub: Hub };

const CLOSE_UNAUTHORIZED = 4401;

function previewOf(message: MessageDto): string {
  if (message.type === "text") return message.body.text ?? "New message";
  if (message.type === "image") return "Photo";
  if (message.type === "video") return "Video";
  if (message.type === "audio") return "Voice message";
  if (message.type === "file") return message.body.caption ?? "File";
  if (message.type === "call") return "Call";
  return "New message";
}

export function registerWebsocket(app: FastifyInstance, deps: Deps): void {
  const { cache, hub } = deps;

  app.get("/v1/ws", { websocket: true }, (socket, req) => {
    void (async () => {
      const url = new URL(req.url, "http://localhost");
      const header = req.headers.authorization;
      const token = url.searchParams.get("token") ?? (header?.startsWith("Bearer ") ? header.slice(7) : null);
      if (!token) {
        socket.close(CLOSE_UNAUTHORIZED, "missing token");
        return;
      }
      let claims: { sub: string; sid: string };
      try {
        claims = await verifyAccessToken(token);
      } catch {
        socket.close(CLOSE_UNAUTHORIZED, "invalid token");
        return;
      }
      if (await cache.get<boolean>("revoked-session:" + claims.sid).catch(() => null)) {
        socket.close(CLOSE_UNAUTHORIZED, "revoked session");
        return;
      }
      const session = await one<{ id: string; display_name: string }>(
        "select s.id, u.display_name from sessions s join users u on u.id = s.user_id " +
          "where s.id = $1 and s.revoked_at is null and s.expires_at > now()",
        [claims.sid],
      );
      if (!session) {
        socket.close(CLOSE_UNAUTHORIZED, "session expired");
        return;
      }

      const client: Client = {
        id: randomUUID(),
        userId: claims.sub,
        sessionId: claims.sid,
        socket: {
          get readyState() {
            return socket.readyState;
          },
          send: (data: string) => socket.send(data),
          close: (code?: number, reason?: string) => socket.close(code, reason),
        },
        connectedAt: Date.now(),
      };
      hub.add(client);
      await hub.onConnect(client).catch((err: unknown) => console.error("[ws] presence error", err));
      hub.sendTo(client, {
        t: "ready",
        userId: claims.sub,
        sessionId: claims.sid,
        serverTime: new Date().toISOString(),
      });

      const userId = claims.sub;
      const displayNameSnapshot = session.display_name;

      socket.on("message", (raw: Buffer | string) => {
        void handleMessage(raw.toString());
      });
      socket.on("error", () => {
        /* close handler runs next */
      });
      socket.on("close", () => {
        void hub.onDisconnect(client);
      });

      async function handleMessage(raw: string): Promise<void> {
        if (raw.length > 256 * 1024) {
          hub.sendTo(client, { t: "error", code: "too_large", message: "Frame too large" });
          return;
        }
        let parsedJson: unknown;
        try {
          parsedJson = JSON.parse(raw);
        } catch {
          hub.sendTo(client, { t: "error", code: "bad_json", message: "Invalid JSON" });
          return;
        }
        const parsed = WsClientFrame.safeParse(parsedJson);
        if (!parsed.success) {
          hub.sendTo(client, { t: "error", code: "bad_frame", message: "Unknown frame" });
          return;
        }
        const frame = parsed.data;
        try {
          await route(frame);
        } catch (err) {
          const e = err as { code?: string; message?: string };
          const known = typeof e.code === "string" && e.code !== "Error";
          const code = known ? (e.code ?? "internal") : "internal";
          hub.sendTo(client, {
            t: "error",
            code,
            message: known ? (e.message ?? "Request failed") : "Request failed",
          });
          if (!known) console.error("[ws] handler error", err);
        }
      }

      async function route(frame: WsClientFrame): Promise<void> {
        switch (frame.t) {
          case "ping":
            // A socket ping keeps the transport alive but must not imply that
            // the user is actively using the app. Presence is refreshed only
            // by an explicit foreground "presence" heartbeat.
            hub.sendTo(client, { t: "pong" });
            return;

          case "message.send": {
            const count = await cache.incr("ws-msg:" + userId, 10).catch(() => 0);
            if (count > 80) throw tooMany("Message rate limit exceeded");
            if (frame.type === "text" && !frame.body.text?.trim()) throw badRequest("Message text is empty");
            const { message, created, members } = await sendMessage({
              userId,
              conversationId: frame.conversationId,
              clientId: frame.clientId,
              type: frame.type,
              body: frame.body as Record<string, unknown>,
              replyTo: frame.replyTo ?? null,
            });
            if (!created) {
              hub.sendTo(client, { t: "message.ack", clientId: frame.clientId, message });
              return;
            }
            hub.sendTo(client, { t: "message.ack", clientId: frame.clientId, message });
            const others = members.filter((id) => id !== userId);
            await hub.deliver(others, { t: "message.new", message });
            for (const peer of hub.socketsFor(userId)) {
              if (peer.id !== client.id) hub.sendTo(peer, { t: "message.new", message });
            }
            // Push every recipient. FCM notification payloads are only drawn
            // by Android when the app is backgrounded, and the client no longer
            // posts local duplicates from the live socket.
            const preview = previewOf(message);
            void sendPush(others, {
              title: displayNameSnapshot,
              body: preview,
              data: { conversationId: message.conversationId, messageId: message.id },
            });
            return;
          }

          case "typing": {
            const memberIdsList = await cachedMemberIds(cache, frame.conversationId);
            if (!memberIdsList.includes(userId)) throw badRequest("Not a member");
            await hub.deliver(
              memberIdsList.filter((id) => id !== userId),
              { t: "typing", conversationId: frame.conversationId, userId, state: frame.state },
            );
            return;
          }

          case "read": {
            await markRead(userId, frame.conversationId, frame.upToSeq);
            await hub.broadcastToConversation(
              frame.conversationId,
              { t: "read", conversationId: frame.conversationId, userId, upToSeq: frame.upToSeq },
              userId,
            );
            return;
          }

          case "delivered":
            await markDelivered(userId, frame.conversationId, frame.upToSeq);
            await hub.broadcastToConversation(
              frame.conversationId,
              { t: "delivered", conversationId: frame.conversationId, userId, upToSeq: frame.upToSeq },
              userId,
            );
            return;

          case "presence": {
            if (frame.state === "active") {
              const wasOnline = await isOnline(userId);
              await markOnline(userId, claims.sid);
              if (!wasOnline) {
                hub.markAnnounced(userId, true);
                await hub.presence(userId, true);
              }
            } else {
              const stillOnline = await markOffline(userId, claims.sid);
              if (!stillOnline) {
                hub.markAnnounced(userId, false);
                await hub.presence(userId, false);
              }
            }
            return;
          }

          case "call.invite": {
            const call = await startCall(userId, frame.conversationId, frame.mode);
            const ids = await memberIds(frame.conversationId);
            const invited = call.participants
              .filter((p) => p.userId !== userId && p.state === "invited")
              .map((p) => p.userId);
            await hub.deliver(invited, { t: "call.ring", call });
            // Keep every device of the caller in sync with the authoritative
            // room, not only the device that pressed Call.
            await hub.deliver(ids, { t: "call.state", call });
            await hub.notifyCallPresence(userId).catch(() => undefined);
            hub.sendTo(client, { t: "call.ring", call });
            void sendPush(invited, {
              title: "Incoming Veil call",
              body: `${displayNameSnapshot} is calling (${call.mode === "video" ? "video" : "voice"})`,
              data: {
                kind: "call",
                callId: call.id,
                conversationId: call.conversationId,
              },
              channel: "calls-v2",
            });
            return;
          }

          case "call.accept": {
            const call = await acceptCall(frame.callId, userId);
            const ids = await memberIds(call.conversationId);
            await hub.deliver(ids, { t: "call.state", call });
            await hub.notifyCallPresence(userId).catch(() => undefined);
            return;
          }

          case "call.reject": {
            const result = await rejectCall(frame.callId, userId);
            const call = result.call;
            const ids = await memberIds(call.conversationId);
            await hub.deliver(ids, { t: "call.state", call });
            await hub.notifyCallPresence(userId).catch(() => undefined);
            // The end transition writes a single durable summary. Previously
            // this emitted "Declined" immediately and the caller's hang-up
            // emitted "Missed", so one declined call left two messages.
            if (result.transitioned) {
              try {
                const sent = await sendMessage({
                  userId,
                  conversationId: call.conversationId,
                  clientId: randomUUID(),
                  type: "call",
                  body: { text: callSummary(call), callId: call.id },
                });
                if (sent.created) {
                  await invalidateMessagePageCache(cache, call.conversationId);
                  await hub.deliver(sent.members, { t: "message.new", message: sent.message });
                }
              } catch { /* the call state still wins */ }
            }
            return;
          }

          case "call.end": {
            const result = await endCall(frame.callId, userId);
            const call = result.call;
            await sendSfuSignal(call.id, userId, { type: "leave" }, 2_000).catch(() => undefined);
            const ids = await memberIds(call.conversationId);
            await hub.deliver(ids, { t: "call.state", call });
            await hub.notifyCallPresence(userId).catch(() => undefined);
            if (result.transitioned) {
              try {
                const sent = await sendMessage({
                  userId,
                  conversationId: call.conversationId,
                  clientId: randomUUID(),
                  type: "call",
                  body: { text: callSummary(call), callId: call.id },
                });
                if (sent.created) {
                  await invalidateMessagePageCache(cache, call.conversationId);
                  await hub.deliver(sent.members, { t: "message.new", message: sent.message });
                }
              } catch { /* the call state still wins */ }
            }
            return;
          }

          case "call.signal": {
            // Signaling is latency sensitive: resolving a call used to take
            // three database round trips for every ICE candidate. The cached
            // routing lookup needs at most one, and usually none.
            const call = await callRouting(frame.callId, userId);
            if (!call) throw badRequest("Not part of this call");
            if (JSON.stringify(frame.data).length > 128 * 1024) throw badRequest("Signal payload too large");
            if (frame.to === "sfu") {
              if (call.provider !== "sfu") throw badRequest("This call does not use the SFU");
              await sendSfuSignal(frame.callId, userId, frame.data);
              return;
            }
            if (!call.participants.includes(frame.to)) throw badRequest("Target is not in this call");
            await hub.deliver([frame.to], {
              t: "call.signal",
              callId: frame.callId,
              from: userId,
              data: frame.data,
            });
            return;
          }
        }
      }
    })().catch((err) => {
      console.error("[ws] connection failed", err);
      try {
        socket.close(1011, "internal error");
      } catch {
        /* already closed */
      }
    });
  });
}
