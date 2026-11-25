import type { CallDto } from "@veil/protocol";
import { AccessToken } from "livekit-server-sdk";
import { config, livekitEnabled } from "../config.js";
import { one, q, tx } from "../db/index.js";
import { badRequest, forbidden, notFound } from "../errors.js";
import { memberIds } from "./conversations.js";

type CallRow = {
  id: string;
  conversation_id: string;
  initiator_id: string | null;
  mode: "audio" | "video";
  provider: "livekit" | "mesh";
  status: CallDto["status"];
  room_name: string | null;
  created_at: Date;
  started_at: Date | null;
  ended_at: Date | null;
};

async function callDto(row: CallRow): Promise<CallDto> {
  const parts = await q<{ user_id: string; state: CallDto["participants"][number]["state"] }>(
    "select user_id, state from call_participants where call_id = $1",
    [row.id],
  );
  return {
    id: row.id,
    conversationId: row.conversation_id,
    initiatorId: row.initiator_id ?? "",
    mode: row.mode,
    provider: row.provider,
    status: row.status,
    participants: parts.map((p) => ({ userId: p.user_id, state: p.state })),
    roomName: row.room_name,
    startedAt: row.started_at ? new Date(row.started_at).toISOString() : null,
    endedAt: row.ended_at ? new Date(row.ended_at).toISOString() : null,
    createdAt: new Date(row.created_at).toISOString(),
  };
}

export async function startCall(userId: string, conversationId: string, mode: "audio" | "video"): Promise<CallDto> {
  const members = await memberIds(conversationId);
  if (!members.includes(userId)) throw forbidden("You are not a member of this conversation");

  const open = await one<CallRow>(
    "select * from calls where conversation_id = $1 and status in ('ringing','active') order by created_at desc limit 1",
    [conversationId],
  );
  if (open) {
    const dto = await callDto(open);
    const mine = dto.participants.find((p) => p.userId === userId);
    if (mine && mine.state !== "declined" && mine.state !== "left") return dto;
  }

  const created = await tx(async (t) => {
    await t.exec(
      "update calls set status = 'ended', ended_at = now() where conversation_id = $1 and status in ('ringing','active')",
      [conversationId],
    );
    const row = await t.one<CallRow>(
      "insert into calls (conversation_id, initiator_id, mode, provider, room_name) values ($1,$2,$3,$4,$5) returning *",
      [conversationId, userId, mode, livekitEnabled() ? "livekit" : "mesh", null],
    );
    if (!row) throw new Error("failed to create call");
    if (livekitEnabled()) {
      await t.exec("update calls set room_name = $1 where id = $2", ["veil_call_" + row.id.replace(/-/g, ""), row.id]);
    }
    for (const member of members) {
      await t.exec("insert into call_participants (call_id, user_id, state) values ($1,$2,$3) on conflict do nothing", [
        row.id,
        member,
        member === userId ? "joined" : "invited",
      ]);
    }
    return row;
  });

  const fresh = await one<CallRow>("select * from calls where id = $1", [created.id]);
  return callDto(fresh!);
}

export async function getCall(callId: string, userId: string): Promise<CallDto> {
  const row = await one<CallRow>("select * from calls where id = $1", [callId]);
  if (!row) throw notFound("Call not found");
  const member = await one<{ user_id: string }>(
    "select user_id from call_participants where call_id = $1 and user_id = $2",
    [callId, userId],
  );
  if (!member) throw forbidden("You are not part of this call");
  return callDto(row);
}

export async function acceptCall(callId: string, userId: string): Promise<CallDto> {
  const row = await one<CallRow>("select * from calls where id = $1", [callId]);
  if (!row) throw notFound("Call not found");
  if (row.status === "ended" || row.status === "declined") throw badRequest("Call has already ended");
  await tx(async (t) => {
    await t.exec(
      "update call_participants set state = 'joined', joined_at = coalesce(joined_at, now()) where call_id = $1 and user_id = $2",
      [callId, userId],
    );
    await t.exec(
      "update calls set status = 'active', started_at = coalesce(started_at, now()) where id = $1 and status = 'ringing'",
      [callId],
    );
  });
  return getCall(callId, userId);
}

export async function rejectCall(callId: string, userId: string): Promise<CallDto> {
  await q("update call_participants set state = 'declined' where call_id = $1 and user_id = $2", [callId, userId]);
  await maybeFinish(callId);
  return getCall(callId, userId);
}

export async function endCall(callId: string, userId: string): Promise<CallDto> {
  const row = await one<CallRow>("select * from calls where id = $1", [callId]);
  if (!row) throw notFound("Call not found");
  await q("update call_participants set state = 'left', left_at = now() where call_id = $1 and state = 'joined'", [callId]);
  await q("update calls set status = 'ended', ended_at = now() where id = $1 and status <> 'ended'", [callId]);
  return callDto({ ...row, status: "ended", ended_at: new Date() });
}

async function maybeFinish(callId: string): Promise<void> {
  const rows = await q<{ state: string; count: string }>(
    "select state, count(*) from call_participants where call_id = $1 group by state",
    [callId],
  );
  const joined = Number(rows.find((r) => r.state === "joined")?.count ?? 0);
  const invited = Number(rows.find((r) => r.state === "invited")?.count ?? 0);
  if (joined === 0 && invited === 0) {
    await q("update calls set status = 'ended', ended_at = now() where id = $1 and status <> 'ended'", [callId]);
  }
}

export async function leaveCall(callId: string, userId: string): Promise<CallDto> {
  await q(
    "update call_participants set state = 'left', left_at = now() where call_id = $1 and user_id = $2 and state = 'joined'",
    [callId, userId],
  );
  await maybeFinish(callId);
  return getCall(callId, userId);
}

export async function livekitToken(callId: string, userId: string, displayName: string): Promise<{
  token: string;
  url: string;
  roomName: string;
}> {
  if (!livekitEnabled()) throw badRequest("LiveKit is not configured; use mesh signaling");
  const call = await one<CallRow>("select * from calls where id = $1", [callId]);
  if (!call) throw notFound("Call not found");
  const member = await one<{ user_id: string }>(
    "select user_id from call_participants where call_id = $1 and user_id = $2",
    [callId, userId],
  );
  if (!member) throw forbidden("You are not part of this call");
  if (!call.room_name) throw badRequest("Call has no room");

  const at = new AccessToken(config.livekit.apiKey, config.livekit.apiSecret, {
    identity: userId,
    name: displayName,
    ttl: 60 * 60 * 2,
  });
  at.addGrant({
    room: call.room_name,
    roomJoin: true,
    canPublish: true,
    canSubscribe: true,
    canPublishData: true,
  });
  const token = await at.toJwt();
  return { token, url: config.livekit.url, roomName: call.room_name };
}
