import { randomUUID } from "node:crypto";
import type { CallDto } from "@veil/protocol";
import { config, sfuEnabled } from "../config.js";
import { one, q, tx } from "../db/index.js";
import { badRequest, forbidden, notFound } from "../errors.js";
import { memberIds } from "./conversations.js";

type ParticipantRow = {
  user_id: string;
  state: CallDto["participants"][number]["state"];
};

type CallRow = {
  id: string;
  conversation_id: string;
  initiator_id: string | null;
  mode: "audio" | "video";
  provider: "sfu" | "mesh";
  status: CallDto["status"];
  room_name: string | null;
  version: string | number;
  created_at: Date;
  started_at: Date | null;
  ended_at: Date | null;
  dormant_until?: Date | null;
  participants?: ParticipantRow[];
};

/** Both callers and the SFU callback need a fast, single-query view of a call. */
const CALL_SELECT =
  "select c.*, coalesce((" +
  "  select json_agg(json_build_object('user_id', cp.user_id, 'state', cp.state) order by cp.user_id)" +
  "  from call_participants cp where cp.call_id = c.id" +
  "), '[]'::json) as participants " +
  "from calls c ";

// Used after an UPDATE ... RETURNING CTE, where the base table alias is `c`.
const CALL_PARTICIPANTS_SELECT =
  " select c.*, coalesce((" +
  "  select json_agg(json_build_object('user_id', cp.user_id, 'state', cp.state) order by cp.user_id)" +
  "  from call_participants cp where cp.call_id = c.id" +
  "), '[]'::json) as participants";

function callDto(row: CallRow): CallDto {
  const parts = row.participants ?? [];
  return {
    id: row.id,
    conversationId: row.conversation_id,
    initiatorId: row.initiator_id ?? "",
    mode: row.mode,
    provider: row.provider,
    status: row.status,
    version: Number(row.version ?? 0),
    participants: parts.map((p) => ({ userId: p.user_id, state: p.state })),
    roomName: row.room_name,
    startedAt: row.started_at ? new Date(row.started_at).toISOString() : null,
    endedAt: row.ended_at ? new Date(row.ended_at).toISOString() : null,
    createdAt: new Date(row.created_at).toISOString(),
  };
}

async function fetchCall(callId: string): Promise<CallRow | null> {
  return one<CallRow>(CALL_SELECT + "where c.id = $1", [callId]);
}

type Routing = { provider: string; participants: string[] };
const routingCache = new Map<string, { value: Routing; expires: number }>();
const ROUTING_TTL_MS = 10_000;

/**
 * Resolve the minimal routing facts for one signaling frame. `getCall` was
 * doing three round trips per ICE candidate; signaling is latency sensitive and
 * the database is remote, so cache the result briefly.
 */
export async function callRouting(callId: string, userId: string): Promise<Routing | null> {
  const key = callId + ":" + userId;
  const cached = routingCache.get(key);
  if (cached && cached.expires > Date.now()) return cached.value;
  const row = await one<{ provider: string; participants: string[] }>(
    "select c.provider, array_agg(cp.user_id)::text[] as participants " +
      "from calls c join call_participants cp on cp.call_id = c.id " +
      "where c.id = $1 and exists (" +
      "  select 1 from call_participants me where me.call_id = c.id and me.user_id = $2" +
      ") group by c.provider",
    [callId, userId],
  );
  if (!row) return null;
  const value = { provider: row.provider, participants: row.participants ?? [] };
  routingCache.set(key, { value, expires: Date.now() + ROUTING_TTL_MS });
  return value;
}

export function invalidateCallRouting(callId: string): void {
  const prefix = callId + ":";
  for (const key of routingCache.keys()) if (key.startsWith(prefix)) routingCache.delete(key);
}

export async function startCall(userId: string, conversationId: string, mode: "audio" | "video"): Promise<CallDto> {
  const members = await memberIds(conversationId);
  if (!members.includes(userId)) throw forbidden("You are not a member of this conversation");

  // Serialize room creation per conversation. Two devices (or a reconnect
  // racing a fresh call) must not both observe "no open room" and insert one.
  return tx(async (t) => {
    await t.q("select pg_advisory_xact_lock(hashtext($1))", ["call-start:" + conversationId]);

    const open = await t.one<CallRow>(
      CALL_SELECT + "where c.conversation_id = $1 and c.status in ('ringing','active') order by c.created_at desc limit 1",
      [conversationId],
    );
    if (open) {
      const dto = callDto(open);
      const mine = dto.participants.find((p) => p.userId === userId);
      if (mine && mine.state === "joined") {
        invalidateCallRouting(open.id);
        return dto;
      }
      // The room deliberately survives when one side leaves or misses. Starting
      // again rejoins that same room and re-invites everyone who is no longer in
      // it. This is how a caller can keep a session open, and how someone can
      // join the still-running room instead of creating a duplicate call.
      await t.q(
        "update call_participants set " +
          "state = case when user_id = $2 then 'joined' else 'invited' end, " +
          "left_at = null, " +
          "joined_at = case when user_id = $2 then coalesce(joined_at, now()) else joined_at end " +
          "where call_id = $1 and (user_id = $2 or state in ('left','declined','missed'))",
        [open.id, userId],
      );
      await t.q(
        "update calls set " +
          "status = case when exists (" +
          "  select 1 from call_participants p where p.call_id = $1 and p.state = 'invited'" +
          ") then 'ringing' else 'active' end, " +
          "started_at = coalesce(started_at, created_at), " +
          "dormant_until = null, ended_at = null " +
          "where id = $1 and status <> 'ended'",
        [open.id],
      );
      invalidateCallRouting(open.id);
      const rejoined = await t.one<CallRow>(CALL_SELECT + "where c.id = $1", [open.id]);
      if (rejoined) return callDto(rejoined);
      throw new Error("failed to rejoin call");
    }

    const callId = randomUUID();
    const provider = config.p2p.enabled && members.length <= 2
      ? "mesh"
      : sfuEnabled() ? "sfu" : "mesh";
    const roomName = provider === "sfu" ? "veil_call_" + callId.replace(/-/g, "") : null;

    const created = await t.one<CallRow>(
      "with ended as (" +
        "  update calls set status = 'ended', ended_at = now()" +
        "  where conversation_id = $1 and status in ('ringing','active')" +
        "), inserted as (" +
        "  insert into calls (id, conversation_id, initiator_id, mode, provider, room_name)" +
        "  values ($2,$1,$3,$4,$5,$6) returning *" +
        "), participants as (" +
        "  insert into call_participants (call_id, user_id, state)" +
        "  select $2, member, case when member = $3 then 'joined' else 'invited' end" +
        "  from unnest($7::uuid[]) as member on conflict do nothing" +
        ") select * from inserted",
      [conversationId, callId, userId, mode, provider, roomName, members],
    );
    if (!created) throw new Error("failed to create call");

    invalidateCallRouting(created.id);
    // Read the row back so the inserted participant trigger's version is
    // included. Returning the raw CTE row would give every new call version 0,
    // which lets a later frame win over a genuinely newer one.
    const fresh = await t.one<CallRow>(CALL_SELECT + "where c.id = $1", [created.id]);
    return callDto(fresh ?? {
      ...created,
      version: 0,
      participants: members.map((member) => ({ user_id: member, state: member === userId ? "joined" : "invited" })),
    });
  });
}

export async function activeCalls(userId: string): Promise<CallDto[]> {
  // Every member of the conversation can see that a room is live, even if
  // they declined or missed the invitation. This is the same audience that
  // receives the durable Call Ended log, so the live "Call ongoing" card is
  // not limited to the people currently carrying the media session.
  const rows = await q<CallRow>(
    CALL_SELECT +
      "where c.status in ('ringing','active') and exists (" +
      "  select 1 from conversation_members m where m.conversation_id = c.conversation_id" +
      "  and m.user_id = $1" +
      ") order by c.created_at desc limit 5",
    [userId],
  );
  return rows.map(callDto);
}

export type CallPresence = {
  userId: string;
  inCall: boolean;
  callId: string | null;
  conversationId: string | null;
  mode: "audio" | "video" | null;
  status: "ringing" | "active" | null;
  version: number;
  updatedAt: string;
};

type PresenceRow = {
  user_id: string;
  id: string;
  conversation_id: string;
  mode: "audio" | "video";
  status: "ringing" | "active";
  version: string | number;
};

const PRESENCE_SELECT =
  "select cp.user_id, c.id, c.conversation_id, c.mode, c.status, c.version " +
  "from call_participants cp join calls c on c.id = cp.call_id " +
  "where cp.state = 'joined' and c.status in ('ringing','active')";

function presenceDto(row: PresenceRow): CallPresence {
  return {
    userId: row.user_id,
    inCall: true,
    callId: row.id,
    conversationId: row.conversation_id,
    mode: row.mode,
    status: row.status,
    version: Number(row.version ?? 0),
    updatedAt: new Date().toISOString(),
  };
}

/** The single server-authoritative call this account is currently joined to. */
export async function callPresenceForUser(userId: string): Promise<CallPresence> {
  const row = await one<PresenceRow>(
    PRESENCE_SELECT + " and cp.user_id = $1 order by c.created_at desc limit 1",
    [userId],
  );
  if (row) return presenceDto(row);
  return {
    userId,
    inCall: false,
    callId: null,
    conversationId: null,
    mode: null,
    status: null,
    version: 0,
    updatedAt: new Date().toISOString(),
  };
}

/**
 * The call state of every DM peer (one latest joined room per peer). This is
 * deliberately independent of the caller's own conversations: if a peer is in
 * a call with someone else, their "In a call" indicator must still be true.
 */
export async function peerCallPresence(userId: string): Promise<CallPresence[]> {
  const rows = await q<PresenceRow>(
    "select distinct on (cp.user_id) cp.user_id, c.id, c.conversation_id, c.mode, c.status, c.version " +
      "from conversation_members me " +
      "join conversation_members peer on peer.conversation_id = me.conversation_id and peer.user_id <> me.user_id " +
      "join call_participants cp on cp.user_id = peer.user_id and cp.state = 'joined' " +
      "join calls c on c.id = cp.call_id and c.status in ('ringing','active') " +
      "where me.user_id = $1 " +
      "order by cp.user_id, c.created_at desc",
    [userId],
  );
  return rows.map(presenceDto);
}

export async function getCall(callId: string, userId: string): Promise<CallDto> {
  const row = await fetchCall(callId);
  if (!row) throw notFound("Call not found");
  if (!(row.participants ?? []).some((p) => p.user_id === userId)) throw forbidden("You are not part of this call");
  return callDto(row);
}

export async function acceptCall(callId: string, userId: string): Promise<CallDto> {
  const row = await fetchCall(callId);
  if (!row) throw notFound("Call not found");
  if (row.status === "ended") throw badRequest("Call has already ended");
  if (!(row.participants ?? []).some((p) => p.user_id === userId)) throw forbidden("You are not part of this call");
  await q(
    "update call_participants set state = 'joined', left_at = null, " +
      "joined_at = coalesce(joined_at, now()) where call_id = $1 and user_id = $2",
    [callId, userId],
  );
  await q(
    "update calls set status = 'active', started_at = coalesce(started_at, created_at), " +
      "dormant_until = null, ended_at = null where id = $1 and status in ('ringing','active')",
    [callId],
  );
  invalidateCallRouting(callId);
  return getCall(callId, userId);
}

/**
 * Restore this account as a joined participant without accepting an
 * invitation. A socket reconnect or app resume must not turn a still-ringing
 * outgoing call into an active one, and it must never create a second room.
 */
export async function rejoinCall(callId: string, userId: string): Promise<CallDto> {
  const row = await fetchCall(callId);
  if (!row) throw notFound("Call not found");
  if (row.status === "ended") throw badRequest("Call has already ended");
  const mine = (row.participants ?? []).find((p) => p.user_id === userId);
  if (!mine) throw forbidden("You are not part of this call");
  if (mine.state === "declined") throw badRequest("This call was declined");
  if (mine.state === "missed") throw badRequest("This call is no longer ringing");
  await q(
    "update call_participants set state = 'joined', left_at = null, " +
      "joined_at = coalesce(joined_at, now()) where call_id = $1 and user_id = $2",
    [callId, userId],
  );
  // Keep a ringing room ringing; only an already-active room stays active.
  await q(
    "update calls set dormant_until = null, ended_at = null " +
      "where id = $1 and status in ('ringing','active')",
    [callId],
  );
  invalidateCallRouting(callId);
  return getCall(callId, userId);
}

/**
 * The SFU reports a peer only after its media connection has actually been
 * established. Promote that participant row to `joined` and publish the new
 * authoritative call state. This is the final reconciliation step that keeps
 * "You're alone" from appearing when both peers are connected: the media
 * server, not a client's local optimistic state, says who is in the room.
 */
export async function markMediaJoined(callId: string, userId: string): Promise<CallDto | null> {
  const row = await fetchCall(callId);
  if (!row) return null;
  if (row.status !== "ringing" && row.status !== "active") return null;
  const mine = (row.participants ?? []).find((p) => p.user_id === userId);
  if (!mine) return null;
  // Only an outstanding invitation is promoted by a media join. A participant
  // who declined, missed, or explicitly left must not be resurrected by a
  // delayed SFU callback; their client has to rejoin through the API.
  if (mine.state === "invited") {
    await q(
      "update call_participants set state = 'joined', left_at = null, " +
        "joined_at = coalesce(joined_at, now()) where call_id = $1 and user_id = $2 and state = 'invited'",
      [callId, userId],
    );
    await q(
      "update calls set " +
        "status = case when exists (" +
        "  select 1 from call_participants p where p.call_id = $1 and p.state = 'invited'" +
        ") then 'ringing' else 'active' end, " +
        "started_at = coalesce(started_at, created_at), " +
        "dormant_until = null, ended_at = null where id = $1 and status in ('ringing','active')",
      [callId],
    );
    invalidateCallRouting(callId);
  }
  const fresh = await fetchCall(callId);
  return fresh ? callDto(fresh) : null;
}

export async function rejectCall(
  callId: string,
  userId: string,
): Promise<{ call: CallDto; transitioned: boolean }> {
  // A decline is an invitation outcome, not a call termination. The caller's
  // room stays alive and can still be joined by anyone who changes their mind.
  await q(
    "update call_participants set state = 'declined', left_at = now() " +
      "where call_id = $1 and user_id = $2",
    [callId, userId],
  );
  const transitioned = await settleCall(callId);
  invalidateCallRouting(callId);
  return { call: await getCall(callId, userId), transitioned };
}

export function callSummary(call: CallDto): string {
  // Discord writes every finished call as "Call Ended"; missed and declined
  // calls are not separate log types. Keep one consistent summary so old and
  // new clients always render the same card.
  const start = call.startedAt ?? call.createdAt;
  const end = call.endedAt ?? new Date().toISOString();
  const seconds = Math.max(0, Math.round((Date.parse(end) - Date.parse(start)) / 1000));
  const minutes = Math.floor(seconds / 60);
  const rest = seconds % 60;
  const duration = minutes > 0 ? `${minutes}m ${String(rest).padStart(2, "0")}s` : `${rest}s`;
  return `Call Ended · ${duration}`;
}

/**
 * Stop an unanswered invitation from ringing forever, but do not end the
 * caller's session. The invitation becomes `missed`; the caller remains in an
 * ongoing call until they explicitly leave or disconnect. This is the crucial
 * difference between a missed invitation and a finished call.
 */
export async function expireRingingInvites(maxAgeSeconds = 35): Promise<CallDto[]> {
  const rows = await q<CallRow>(
    CALL_SELECT +
      "where c.status = 'ringing' and c.created_at < now() - ($1::text || ' seconds')::interval",
    [String(maxAgeSeconds)],
  );
  const updated: CallDto[] = [];
  for (const row of rows) {
    await q(
      "update call_participants set state = 'missed', left_at = coalesce(left_at, now()) " +
        "where call_id = $1 and state = 'invited'",
      [row.id],
    );
    await settleCall(row.id);
    invalidateCallRouting(row.id);
    const fresh = await fetchCall(row.id);
    if (fresh) updated.push(callDto(fresh));
  }
  return updated;
}

/**
 * Hanging up is a per-participant action, not "destroy the room". If someone
 * leaves a 1:1 call the other person stays connected and keeps the call open;
 * it only becomes `ended` once nobody is still joined. The client sends the
 * same `call.end` command it always did, so every platform gets the fixed
 * behavior without a protocol change.
 */
export async function endCall(callId: string, userId: string): Promise<{ call: CallDto; transitioned: boolean }> {
  return leaveCall(callId, userId);
}

/**
 * Apply the two settlement rules that are independent of why an invitation
 * changed:
 *   1. If nobody is joined, the call is genuinely over.
 *   2. If a ringing call resolves every invitation and the caller is still
 *      there, it becomes an active solo room instead of ending.
 * A `missed` or `declined` invitation never triggers rule 1 by itself.
 */
async function settleCall(callId: string): Promise<boolean> {
  const call = await one<{ status: string }>("select status from calls where id = $1", [callId]);
  if (!call || call.status === "ended") return false;
  const rows = await q<{ state: string; count: string }>(
    "select state, count(*) from call_participants where call_id = $1 group by state",
    [callId],
  );
  const joined = Number(rows.find((r) => r.state === "joined")?.count ?? 0);
  if (joined === 0) {
    const ended = await q<{ id: string }>(
      "update calls set status = 'ended', ended_at = now() where id = $1 and status <> 'ended' returning id",
      [callId],
    );
    return ended.length > 0;
  }
  const invited = Number(rows.find((r) => r.state === "invited")?.count ?? 0);
  if (call.status === "ringing" && invited === 0) {
    await q(
      "update calls set status = 'active', started_at = coalesce(started_at, created_at) " +
        "where id = $1 and status = 'ringing'",
      [callId],
    );
  }
  return false;
}

export async function leaveCall(
  callId: string,
  userId: string,
): Promise<{ call: CallDto; transitioned: boolean }> {
  const row = await fetchCall(callId);
  if (!row) throw notFound("Call not found");
  if (!(row.participants ?? []).some((p) => p.user_id === userId)) throw forbidden("You are not part of this call");
  await q(
    "update call_participants set state = 'left', left_at = now() where call_id = $1 and user_id = $2 and state = 'joined'",
    [callId, userId],
  );
  const transitioned = await settleCall(callId);
  invalidateCallRouting(callId);
  return { call: await getCall(callId, userId), transitioned };
}

/**
 * Socket/process disconnect, as opposed to the user pressing End. The last
 * joined participant is removed immediately, but the room is retained in a
 * dormant state for three minutes. A manual `call.start` can reuse it; the
 * cleanup sweeper ends it and writes the single Call Ended log on expiry.
 */
export async function disconnectCall(
  callId: string,
  userId: string,
): Promise<{ call: CallDto; transitioned: boolean }> {
  const row = await fetchCall(callId);
  if (!row) throw notFound("Call not found");
  if (!(row.participants ?? []).some((p) => p.user_id === userId)) throw forbidden("You are not part of this call");
  await q(
    "update call_participants set state = 'left', left_at = now() where call_id = $1 and user_id = $2 and state = 'joined'",
    [callId, userId],
  );
  const counts = await q<{ state: string; count: string }>(
    "select state, count(*) from call_participants where call_id = $1 group by state",
    [callId],
  );
  const joined = Number(counts.find((r) => r.state === "joined")?.count ?? 0);
  if (joined === 0) {
    await q(
      "update call_participants set state = 'missed', left_at = coalesce(left_at, now()) " +
        "where call_id = $1 and state = 'invited'",
      [callId],
    );
    await q(
      "update calls set status = 'active', started_at = coalesce(started_at, created_at), " +
        "dormant_until = now() + interval '3 minutes', ended_at = null " +
        "where id = $1 and status <> 'ended'",
      [callId],
    );
  } else {
    await settleCall(callId);
  }
  invalidateCallRouting(callId);
  return { call: await getCall(callId, userId), transitioned: false };
}

/** End dormant rooms whose reconnect/rejoin window has elapsed. */
export async function expireDormantCalls(): Promise<CallDto[]> {
  const expired = await q<{ id: string }>(
    "update calls set status = 'ended', ended_at = now(), dormant_until = null " +
      "where status = 'active' and dormant_until is not null and dormant_until <= now() returning id",
  );
  const out: CallDto[] = [];
  for (const row of expired) {
    invalidateCallRouting(row.id);
    const fresh = await fetchCall(row.id);
    if (fresh) out.push(callDto(fresh));
  }
  return out;
}
