import { randomBytes } from "node:crypto";
import { exec, one, q } from "../db/index.js";
import { iceServers } from "../config.js";
import { getCall } from "./calls.js";

const SESSION_TTL_MS = 10 * 60 * 1000;

type SessionRow = {
  token: string;
  call_id: string;
  user_id: string;
  peer_id: string;
  room_name: string | null;
  status: string;
  expires_at: Date;
  last_seen_at: Date;
};

/** Register the short-lived session the Broadcast Upload Extension fetches. */
export async function createScreenSession(callId: string, userId: string) {
  const call = await getCall(callId, userId);
  if (call.status !== "ringing" && call.status !== "active") {
    throw new Error("This call has already ended");
  }
  if (call.provider !== "sfu") {
    throw new Error("This call does not use the SFU");
  }
  const token = randomBytes(32).toString("base64url");
  const peerId = `${userId}:screen`;
  const expires = new Date(Date.now() + SESSION_TTL_MS);
  await q(
    "insert into screen_sessions (token, call_id, user_id, peer_id, room_name, expires_at) values ($1,$2,$3,$4,$5,$6)",
    [token, callId, userId, peerId, call.roomName, expires],
  );
  return {
    token,
    callId,
    userId,
    peerId,
    roomName: call.roomName,
    iceServers: iceServers(),
    expiresAt: expires.toISOString(),
    status: "pending" as const,
  };
}

export async function getScreenSession(token: string): Promise<SessionRow | null> {
  const row = await one<SessionRow>(
    "select token, call_id, user_id, peer_id, room_name, status, expires_at, last_seen_at " +
      "from screen_sessions where token = $1 and expires_at > now()",
    [token],
  );
  return row;
}

export async function screenSessionPayload(token: string) {
  const row = await getScreenSession(token);
  if (!row) return null;
  return {
    token: row.token,
    callId: row.call_id,
    userId: row.user_id,
    peerId: row.peer_id,
    roomName: row.room_name,
    iceServers: iceServers(),
    expiresAt: row.expires_at.toISOString(),
    lastSeenAt: row.last_seen_at.toISOString(),
    status: row.status,
  };
}

export async function screenSessionForPeer(callId: string, peerId: string): Promise<SessionRow | null> {
  return one<SessionRow>(
    "select token, call_id, user_id, peer_id, room_name, status, expires_at, last_seen_at " +
      "from screen_sessions where call_id = $1 and peer_id = $2 and expires_at > now() " +
      "order by created_at desc limit 1",
    [callId, peerId],
  );
}

export async function appendScreenEvent(token: string, data: Record<string, unknown>): Promise<void> {
  await q("insert into screen_session_events (token, data) values ($1,$2)", [token, data]);
  // The extension polls quickly; keep the table bounded even if a broadcast
  // crashes without calling /end.
  await exec("delete from screen_session_events where created_at < now() - interval '3 minutes'");
}

export async function screenEvents(token: string, after: number): Promise<Array<{ id: string; data: unknown }>> {
  const rows = await q<{ id: string; data: unknown }>(
    "select id, data from screen_session_events where token = $1 and id > $2 order by id asc limit 200",
    [token, after],
  );
  return rows;
}

export async function touchScreenSession(token: string): Promise<void> {
  await q(
    "update screen_sessions set last_seen_at = now(), status = 'streaming', expires_at = now() + interval '10 minutes' where token = $1",
    [token],
  );
}

export async function endScreenSession(token: string): Promise<void> {
  await q("update screen_sessions set status = 'ended', expires_at = now() where token = $1", [token]);
}
