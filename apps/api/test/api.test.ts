import { after, before, test } from "node:test";
import assert from "node:assert/strict";
import { generateKeyPairSync, randomUUID } from "node:crypto";
import http from "node:http";
import { once } from "node:events";
import { gzipSync, gunzipSync } from "node:zlib";
import { WebSocket } from "ws";
import type { AddressInfo } from "node:net";
import type { Server } from "../src/server.js";
import { q } from "../src/db/index.js";

const prefix = "t_" + Math.random().toString(36).slice(2, 8);
let base = "";
let srv: Server;
let stopTelegram: () => Promise<void>;

const fakeTelegram = {
  docs: new Map<string, Buffer>(),
  uploads: [] as Buffer[],
  server: null as http.Server | null,
  url: "",
};

function device(name: string) {
  return { id: randomUUID(), name, platform: "ios" as const };
}

async function api(path: string, opts: { method?: string; token?: string; body?: unknown; form?: FormData } = {}) {
  const res = await fetch(base + path, {
    method: opts.method ?? (opts.body || opts.form ? "POST" : "GET"),
    headers: {
      ...(opts.token ? { authorization: "Bearer " + opts.token } : {}),
      ...(opts.body ? { "content-type": "application/json" } : {}),
    },
    body: opts.form ?? (opts.body ? JSON.stringify(opts.body) : undefined),
  });
  const text = await res.text();
  let data: unknown;
  try {
    data = JSON.parse(text);
  } catch {
    data = text;
  }
  if (!res.ok) throw new Error(path + " -> " + res.status + " " + text);
  return data as any;
}

async function waitFor(predicate: () => boolean, timeoutMs = 4000, label = "condition"): Promise<void> {
  const start = Date.now();
  while (Date.now() - start < timeoutMs) {
    if (predicate()) return;
    await new Promise((r) => setTimeout(r, 40));
  }
  throw new Error("timed out waiting for " + label);
}

before(async () => {
  const server = await import("../src/server.js");
  const { config } = await import("../src/config.js");
  const { migrate } = await import("../src/db/migrate.js");
  await migrate();
  (config as any).env = "test";

  // A local stand-in for the Telegram Bot API, so archival is tested for real.
  const tg = http.createServer((req, res) => {
    const chunks: Buffer[] = [];
    req.on("data", (c) => chunks.push(c));
    req.on("end", () => {
      const body = Buffer.concat(chunks);
      const url = new URL(req.url ?? "/", "http://localhost");
      res.setHeader("content-type", "application/json");
      if (url.pathname.endsWith("/getMe")) {
        res.end(JSON.stringify({ ok: true, result: { id: 42, username: "veil_test_bot" } }));
        return;
      }
      if (url.pathname.endsWith("/sendDocument")) {
        const contentType = String(req.headers["content-type"] ?? "");
        const boundary = contentType.split("boundary=")[1] ?? "";
        // Extract the "document" part from the multipart body. This works for
        // gzip archive segments and for raw image/video media mirror uploads.
        const marker = body.indexOf(Buffer.from('name="document"'));
        const headerEnd = marker >= 0 ? body.indexOf(Buffer.from("\r\n\r\n"), marker) : -1;
        const start = headerEnd >= 0 ? headerEnd + 4 : body.indexOf(Buffer.from([0x1f, 0x8b]));
        const end = body.indexOf(Buffer.from("\r\n--" + boundary), start);
        const payload = body.subarray(start, end > start ? end : body.length);
        fakeTelegram.uploads.push(payload);
        const id = "file_" + fakeTelegram.docs.size;
        fakeTelegram.docs.set(id, payload);
        res.end(
          JSON.stringify({
            ok: true,
            result: {
              message_id: 900 + fakeTelegram.docs.size,
              chat: { id: -100123 },
              document: { file_id: id, file_size: payload.length },
            },
          }),
        );
        return;
      }
      if (url.pathname.endsWith("/getFile")) {
        const fileId = url.searchParams.get("file_id") ?? "";
        res.end(JSON.stringify({ ok: true, result: { file_path: "docs/" + fileId + ".gz", file_size: fakeTelegram.docs.get(fileId)?.length ?? 0 } }));
        return;
      }
      if (url.pathname.startsWith("/file/bot")) {
        const fileId = url.pathname.split("/").pop()!.replace(".gz", "");
        const data = fakeTelegram.docs.get(fileId);
        if (!data) {
          res.statusCode = 404;
          res.end("not found");
          return;
        }
        res.setHeader("content-type", "application/octet-stream");
        res.end(data);
        return;
      }
      res.end(JSON.stringify({ ok: false, error_code: 404, description: "unknown method" }));
    });
  });
  tg.listen(0, "127.0.0.1");
  await once(tg, "listening");
  fakeTelegram.server = tg;
  fakeTelegram.url = "http://127.0.0.1:" + (tg.address() as AddressInfo).port;
  stopTelegram = async () => {
    tg.close();
    await once(tg, "close").catch(() => undefined);
  };

  srv = await server.buildServer();
  await srv.app.listen({ port: 0, host: "127.0.0.1" });
  const addr = srv.app.server.address() as AddressInfo;
  base = "http://127.0.0.1:" + addr.port;
  // Absolute avatar URLs must point at this test server, not at whatever
  // PUBLIC_URL the developer's .env happens to contain.
  (config as any).publicUrl = base;

  // Tests use the fake Telegram sink and local spool, not live B2 or the
  // production Cloudflare/Telegram media gateway.
  (config as any).b2 = { ...config.b2, keyId: "", applicationKey: "", bucket: "" };
  (config as any).mediaPublic = { ...config.mediaPublic, base: "", streamBase: "" };
  (config as any).telegramGateway = { ...config.telegramGateway, url: "", secret: "" };
  (config as any).telegram.botToken = "123456:TEST";
  (config as any).telegram.chatId = "-100123";
  (config as any).telegram.apiBase = fakeTelegram.url;
});

after(async () => {
  const { q } = await import("../src/db/index.js");
  await q("delete from users where handle like $1", [prefix + "%"]);
  await srv.app.close();
  await stopTelegram();
  const db = await import("../src/db/index.js");
  await db.closeDb();
});

test("auth: register, login, refresh, logout", async () => {
  const username = prefix + "_auth";
  const reg = await api("/v1/auth/register", {
    body: { username, password: "password-123", displayName: "Auth User", device: device("iPhone") },
  });
  assert.ok(reg.accessToken);
  assert.ok(reg.refreshToken);
  assert.equal(reg.user.username, username);

  const dup = await fetch(base + "/v1/auth/register", {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: JSON.stringify({ username, password: "password-123", displayName: "x", device: device("d") }),
  });
  assert.equal(dup.status, 409);

  const login = await api("/v1/auth/login", {
    body: { username, password: "password-123", device: device("Android") },
  });
  assert.equal(login.user.id, reg.user.id);

  const refreshed = await api("/v1/auth/refresh", {
    body: { refreshToken: login.refreshToken, deviceId: login.deviceId },
  });
  // Two tokens minted in the same second are byte-identical (same claims), so
  // assert the token works rather than that its text changed.
  assert.ok(refreshed.accessToken);
  // The refresh token is stable on purpose: rotating it signs people out when
  // a response is lost or two refreshes race.
  assert.equal(refreshed.refreshToken, login.refreshToken, "refresh token does not rotate");
  const me = await api("/v1/users/me", { token: refreshed.accessToken });
  assert.equal(me.id, reg.user.id);

  const secondRefresh = await api("/v1/auth/refresh", {
    body: { refreshToken: login.refreshToken, deviceId: login.deviceId },
  });
  assert.ok(secondRefresh.accessToken, "same refresh token keeps working");

  const wrongDevice = await fetch(base + "/v1/auth/refresh", {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: JSON.stringify({ refreshToken: login.refreshToken, deviceId: randomUUID() }),
  });
  assert.equal(wrongDevice.status, 401);

  await api("/v1/auth/logout", { method: "POST", token: refreshed.accessToken });
  const afterLogout = await fetch(base + "/v1/users/me", { headers: { authorization: "Bearer " + refreshed.accessToken } });
  assert.equal(afterLogout.status, 401);

  const badLogin = await fetch(base + "/v1/auth/login", {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: JSON.stringify({ username, password: "wrong-password", device: device("x") }),
  });
  assert.equal(badLogin.status, 401);
});

test("chat: conversations, messages, idempotency, receipts", async () => {
  const alice = await api("/v1/auth/register", {
    body: { username: prefix + "_alice", password: "password-123", displayName: "Alice", device: device("iPhone") },
  });
  const bob = await api("/v1/auth/register", {
    body: { username: prefix + "_bob", password: "password-123", displayName: "Bob", device: device("Pixel") },
  });

  const search = await api("/v1/users?q=" + prefix + "_bob", { token: alice.accessToken });
  assert.equal(search[0].id, bob.user.id);

  const conv = await api("/v1/conversations", {
    token: alice.accessToken,
    body: { kind: "direct", memberIds: [bob.user.id] },
  });
  assert.equal(conv.kind, "direct");
  assert.equal(conv.members.length, 2);

  const again = await api("/v1/conversations", {
    token: bob.accessToken,
    body: { kind: "direct", memberIds: [alice.user.id] },
  });
  assert.equal(again.id, conv.id, "direct chat should be deduplicated");

  const clientId = randomUUID();
  const first = await api("/v1/conversations/" + conv.id + "/messages", {
    token: alice.accessToken,
    body: { clientId, type: "text", body: { text: "first message" } },
  });
  assert.equal(first.created, true);

  const dupe = await api("/v1/conversations/" + conv.id + "/messages", {
    token: alice.accessToken,
    body: { clientId, type: "text", body: { text: "first message" } },
  });
  assert.equal(dupe.created, false);
  assert.equal(dupe.message.id, first.message.id);

  for (let i = 0; i < 5; i += 1) {
    await api("/v1/conversations/" + conv.id + "/messages", {
      token: alice.accessToken,
      body: { clientId: randomUUID(), type: "text", body: { text: "msg " + i } },
    });
  }

  const page = await api("/v1/conversations/" + conv.id + "/messages?limit=3", { token: bob.accessToken });
  assert.equal(page.messages.length, 3);
  assert.equal(page.hasMore, true);
  assert.equal(page.messages[2].body.text, "msg 4");

  const older = await api("/v1/conversations/" + conv.id + "/messages?limit=10&before=" + page.messages[0].seq, {
    token: bob.accessToken,
  });
  assert.equal(older.messages.length, 3);
  assert.equal(older.messages[0].body.text, "first message");

  const listBob = await api("/v1/conversations", { token: bob.accessToken });
  const bobsConv = listBob.find((c: any) => c.id === conv.id);
  assert.equal(bobsConv.unreadCount, 6);

  const latest = page.messages[2].seq;
  await api("/v1/conversations/" + conv.id + "/read", { token: bob.accessToken, body: { upToSeq: latest } });
  const afterRead = await api("/v1/conversations", { token: bob.accessToken });
  assert.equal(afterRead.find((c: any) => c.id === conv.id).unreadCount, 0);

  const reply = await api("/v1/conversations/" + conv.id + "/messages", {
    token: bob.accessToken,
    body: {
      clientId: randomUUID(),
      type: "text",
      body: { text: "a reply" },
      replyTo: first.message.id,
    },
  });
  assert.equal(reply.message.replyTo, first.message.id, "reply target is stored");

  const withReply = await api("/v1/conversations/" + conv.id + "/messages?limit=30", { token: alice.accessToken });
  const replied = withReply.messages.find((m: any) => m.id === reply.message.id);
  assert.equal(replied.body.text, "a reply");
  assert.equal(replied.replyTo, first.message.id);

  const edited = await api("/v1/messages/" + first.message.id, {
    method: "PATCH",
    token: alice.accessToken,
    body: { text: "edited message" },
  });
  assert.equal(edited.body.text, "edited message");
  assert.ok(edited.editedAt);

  const deleted = await api("/v1/messages/" + first.message.id, { method: "DELETE", token: alice.accessToken });
  assert.ok(deleted.deletedAt);
  assert.deepEqual(deleted.body, {});

  // Hard delete: the row is gone from the database, not a "deleted" tombstone.
  const gone = await fetch(base + "/v1/messages/" + first.message.id, {
    headers: { authorization: "Bearer " + alice.accessToken },
  });
  assert.equal(gone.status, 404);

  await api("/v1/conversations/" + conv.id + "/messages", {
    token: alice.accessToken,
    body: { clientId: randomUUID(), type: "text", body: { text: "cache invalidation check" } },
  });
  const refreshedLatest = await api("/v1/conversations/" + conv.id + "/messages?limit=10", { token: bob.accessToken });
  assert.equal(refreshedLatest.messages.at(-1).body.text, "cache invalidation check");
  assert.ok(
    !refreshedLatest.messages.some((message: any) => message.id === first.message.id),
    "hard-deleted message must not be returned in history",
  );

  const outsider = await api("/v1/auth/register", {
    body: { username: prefix + "_eve", password: "password-123", displayName: "Eve", device: device("web") },
  });
  const forbidden = await fetch(base + "/v1/conversations/" + conv.id + "/messages", {
    headers: { authorization: "Bearer " + outsider.accessToken },
  });
  assert.equal(forbidden.status, 403);

  const group = await api("/v1/conversations", {
    token: alice.accessToken,
    body: { kind: "group", title: "Team", memberIds: [bob.user.id, outsider.user.id], retentionDays: 7 },
  });
  assert.equal(group.kind, "group");
  assert.equal(group.title, "Team");
  assert.equal(group.retentionDays, 7);
});

test("media: upload, download, membership enforcement", async () => {
  const alice = await api("/v1/auth/register", {
    body: { username: prefix + "_media_alice", password: "password-123", displayName: "Alice M", device: device("iPhone2") },
  });
  const bob = await api("/v1/auth/register", {
    body: { username: prefix + "_media_bob", password: "password-123", displayName: "Bob M", device: device("Pixel2") },
  });
  const conv = await api("/v1/conversations", {
    token: alice.accessToken,
    body: { kind: "direct", memberIds: [bob.user.id] },
  });

  const form = new FormData();
  form.set("file", new Blob([Buffer.from("hello file bytes")], { type: "text/plain" }), "note.txt");
  const uploaded = await api("/v1/media", { token: alice.accessToken, form });
  assert.equal(uploaded.kind, "file");
  assert.equal(uploaded.bytes, 16);

  const msg = await api("/v1/conversations/" + conv.id + "/messages", {
    token: alice.accessToken,
    body: { clientId: randomUUID(), type: "file", body: { attachmentIds: [uploaded.id] } },
  });
  assert.equal(msg.message.attachments.length, 1);
  assert.equal(msg.message.attachments[0].filename, "note.txt");

  const download = await fetch(base + uploaded.url, { headers: { authorization: "Bearer " + bob.accessToken } });
  assert.equal(download.status, 200);
  assert.equal(await download.text(), "hello file bytes");

  const outsider = await api("/v1/auth/register", {
    body: { username: prefix + "_media_eve", password: "password-123", displayName: "Eve M", device: device("web2") },
  });
  const denied = await fetch(base + uploaded.url, { headers: { authorization: "Bearer " + outsider.accessToken } });
  assert.equal(denied.status, 403);

  // Images are mirrored to Telegram on upload. Delete the local copy and
  // fetch again to exercise the Telegram download + local cache fallback.
  const png = Buffer.from(
    "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAFgwJ/lK3g9QAAAABJRU5ErkJggg==",
    "base64",
  );
  const imageForm = new FormData();
  imageForm.set("file", new Blob([png], { type: "image/png" }), "pixel.png");
  const image = await api("/v1/media", { token: alice.accessToken, form: imageForm });
  assert.equal(image.kind, "image");

  const { one } = await import("../src/db/index.js");
  let attachment: { telegram_file_id: string | null; storage_key: string } | null = null;
  for (let i = 0; i < 50; i += 1) {
    attachment = await one<{ telegram_file_id: string | null; storage_key: string }>(
      "select telegram_file_id, storage_key from attachments where id = $1",
      [image.id],
    );
    if (attachment?.telegram_file_id) break;
    await new Promise((r) => setTimeout(r, 100));
  }
  assert.ok(attachment?.telegram_file_id, "image was mirrored to Telegram");
  const { storagePath } = await import("../src/services/media.js");
  const { unlink } = await import("node:fs/promises");
  await unlink(storagePath(attachment!.storage_key));

  const fallback = await fetch(base + image.url, { headers: { authorization: "Bearer " + alice.accessToken } });
  assert.equal(fallback.status, 200);
  assert.deepEqual(Buffer.from(await fallback.arrayBuffer()), png, "media falls back to Telegram bytes");
  const cached = await one<{ n: number }>("select count(*)::int as n from attachments where id = $1", [image.id]);
  assert.equal(cached?.n, 1);
});

test("profile: uploaded avatar is public, cache-busted, and survives profile edits", async () => {
  const alice = await api("/v1/auth/login", {
    body: { username: prefix + "_alice", password: "password-123", device: device("iPhoneAvatar") },
  });
  const png = Buffer.from(
    "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAFgwJ/lK3g9QAAAABJRU5ErkJggg==",
    "base64",
  );
  const form = new FormData();
  form.set("file", new Blob([png], { type: "image/png" }), "avatar.png");
  const updated = await api("/v1/users/me/avatar", { token: alice.accessToken, form });
  assert.match(updated.avatarUrl, /\/v1\/avatars\/[0-9a-f-]+\?v=/);

  const publicAvatar = await fetch(updated.avatarUrl);
  assert.equal(publicAvatar.status, 200);
  assert.equal(publicAvatar.headers.get("content-type"), "image/png");
  assert.deepEqual(Buffer.from(await publicAvatar.arrayBuffer()), png);

  const patched = await api("/v1/users/me", {
    method: "PATCH",
    token: alice.accessToken,
    body: { displayName: "Alice Avatar" },
  });
  assert.equal(patched.avatarUrl, updated.avatarUrl, "PATCH keeps the uploaded avatar");

  const cleared = await api("/v1/users/me/avatar", { method: "DELETE", token: alice.accessToken });
  assert.equal(cleared.ok, true);
  const afterDelete = await api("/v1/users/me", { token: alice.accessToken });
  assert.equal(afterDelete.avatarUrl, null);
});

test("realtime: websocket delivery, typing, read, presence", async () => {
  const alice = await api("/v1/auth/login", {
    body: { username: prefix + "_alice", password: "password-123", device: device("iPhone3") },
  });
  const bob = await api("/v1/auth/login", {
    body: { username: prefix + "_bob", password: "password-123", device: device("Pixel3") },
  });
  const conv = (await api("/v1/conversations", { token: alice.accessToken })).find((c: any) => c.kind === "direct");

  const frames: any[] = [];
  const ws = new WebSocket(base.replace("http", "ws") + "/v1/ws?token=" + bob.accessToken);
  ws.on("message", (raw) => frames.push(JSON.parse(raw.toString())));
  await once(ws, "open");
  await waitFor(() => frames.some((f) => f.t === "ready"), 5000, "ready frame");

  const sent = await api("/v1/conversations/" + conv.id + "/messages", {
    token: alice.accessToken,
    body: { clientId: randomUUID(), type: "text", body: { text: "ws hello" } },
  });
  await waitFor(() => frames.some((f) => f.t === "message.new" && f.message.id === sent.message.id), 5000, "message.new");
  assert.equal(frames.find((f) => f.t === "message.new").message.body.text, "ws hello");

  ws.send(JSON.stringify({ t: "typing", conversationId: conv.id, state: "start" }));
  ws.send(JSON.stringify({ t: "delivered", conversationId: conv.id, upToSeq: sent.message.seq }));
  ws.send(JSON.stringify({ t: "read", conversationId: conv.id, upToSeq: sent.message.seq }));
  ws.send(JSON.stringify({ t: "ping" }));
  await waitFor(() => frames.some((f) => f.t === "pong"), 3000, "pong");

  // Alice should observe Bob's read receipt and typing indicator.
  const aliceFrames: any[] = [];
  const aliceWs = new WebSocket(base.replace("http", "ws") + "/v1/ws?token=" + alice.accessToken);
  aliceWs.on("message", (raw) => aliceFrames.push(JSON.parse(raw.toString())));
  await once(aliceWs, "open");
  await waitFor(() => aliceFrames.some((f) => f.t === "ready"), 5000, "alice ready");
  ws.send(JSON.stringify({ t: "typing", conversationId: conv.id, state: "stop" }));
  await waitFor(() => aliceFrames.some((f) => f.t === "typing" && f.userId === bob.user.id), 4000, "typing relay");

  // A socket connect alone is not presence. Only an explicit foreground
  // heartbeat may announce the user online, and background immediately stops.
  assert.equal(aliceFrames.some((f) => f.t === "presence" && f.online === true), false);
  ws.send(JSON.stringify({ t: "presence", state: "active" }));
  await waitFor(() => aliceFrames.some((f) => f.t === "presence" && f.online === true && f.userId === bob.user.id), 4000, "presence on");
  ws.send(JSON.stringify({ t: "presence", state: "background" }));
  await waitFor(() => aliceFrames.some((f) => f.t === "presence" && f.online === false && f.userId === bob.user.id), 4000, "presence off");

  const conversation = (await api("/v1/conversations", { token: alice.accessToken }))
    .find((c: any) => c.id === conv.id);
  assert.ok(conversation.peerLastReadSeq >= sent.message.seq, "peer read cursor is persisted");
  assert.ok(conversation.peerLastDeliveredSeq >= sent.message.seq, "peer delivered cursor is persisted");

  ws.close();
  aliceWs.close();
});

test("calls: start, accept, SFU signaling, end", async () => {
  const alice = await api("/v1/auth/login", {
    body: { username: prefix + "_alice", password: "password-123", device: device("iPhone4") },
  });
  const bob = await api("/v1/auth/login", {
    body: { username: prefix + "_bob", password: "password-123", device: device("Pixel4") },
  });
  const conv = (await api("/v1/conversations", { token: alice.accessToken })).find((c: any) => c.kind === "direct");

  // Incoming calls are server events, not a locally invented ringing state.
  const bobFrames: any[] = [];
  const bobWs = new WebSocket(base.replace("http", "ws") + "/v1/ws?token=" + bob.accessToken);
  bobWs.on("message", (raw) => bobFrames.push(JSON.parse(raw.toString())));
  await once(bobWs, "open");
  await waitFor(() => bobFrames.some((f) => f.t === "ready"), 5000, "bob ready");

  const call = await api("/v1/calls", { token: alice.accessToken, body: { conversationId: conv.id, mode: "video" } });
  assert.equal(call.status, "ringing");
  assert.ok(call.version > 0, "new calls start with a positive state version");
  await waitFor(
    () => bobFrames.some((f) => f.t === "call.ring" && f.call.id === call.id),
    5000,
    "server call.ring",
  );
  const ring = bobFrames.find((f) => f.t === "call.ring" && f.call.id === call.id);
  assert.equal(ring.call.participants.find((p: any) => p.userId === bob.user.id)?.state, "invited");
  await waitFor(
    () => bobFrames.some((f) => f.t === "call.presence" && f.userId === alice.user.id && f.inCall),
    5000,
    "server call.presence for a peer in a live call",
  );

  assert.ok(["sfu", "mesh"].includes(call.provider));
  if (call.provider === "sfu") assert.ok(call.roomName);
  else assert.equal(call.roomName, null);

  const accepted = await api("/v1/calls/" + call.id + "/accept", { method: "POST", token: bob.accessToken });
  assert.equal(accepted.status, "active");
  assert.ok(accepted.version > call.version, "accept advances the call version");
  assert.ok(accepted.startedAt);
  const presence = await api("/v1/calls/presence", { token: bob.accessToken });
  assert.ok(
    presence.some((p: any) => p.userId === alice.user.id && p.inCall && p.callId === call.id),
    "a peer's live call is visible from every DM, through server presence",
  );
  await waitFor(
    () => bobFrames.some((f) => f.t === "call.state" && f.call.id === call.id && f.call.status === "active"),
    5000,
    "server call.state after accept",
  );
  bobWs.close();

  assert.equal(accepted.participants.length, 2);

  if (call.provider === "sfu") {
    const live = await api("/v1/calls/" + call.id + "/token", { method: "POST", token: bob.accessToken });
    assert.equal(live.provider, "sfu");
    assert.ok(live.url);
    assert.ok(Array.isArray(live.iceServers) && live.iceServers.length > 0);
  }

  if (call.provider === "sfu") {
    // Broadcast Upload Extension handoff: the app creates a short-lived
    // session, the extension fetches it directly, and ending it invalidates
    // the token. No App Group is involved.
    const screen = await api("/v1/calls/" + call.id + "/screen-session", {
      method: "POST",
      token: bob.accessToken,
    });
    assert.ok(screen.token);
    assert.equal(screen.callId, call.id);
    assert.equal(screen.peerId, bob.user.id + ":screen");
    assert.ok(screen.roomName);

    const fetched = await api("/v1/screen-sessions/" + screen.token);
    assert.equal(fetched.status, "pending");
    assert.equal(fetched.userId, bob.user.id);
    assert.ok(fetched.lastSeenAt, "the monitor can distinguish a live extension from a cancelled picker");

    await api("/v1/screen-sessions/" + screen.token + "/end", { method: "POST" });
    const expired = await fetch(base + "/v1/screen-sessions/" + screen.token);
    assert.equal(expired.status, 404, "ended screen session is invalidated");

    const unknown = await fetch(base + "/v1/screen-sessions/not-a-token");
    assert.equal(unknown.status, 404);
  }

  // Hanging up is per-participant. Alice leaving must not tear down Bob's
  // side of the room, and no call log is written until the last person leaves.
  const aliceLeft = await api("/v1/calls/" + call.id + "/end", { method: "POST", token: alice.accessToken });
  assert.equal(aliceLeft.status, "active", "one participant leaving keeps the call open");
  assert.ok(aliceLeft.version > accepted.version, "leaving advances the call version");
  assert.equal(
    aliceLeft.participants.find((p: any) => p.userId === alice.user.id)?.state,
    "left",
  );
  const aliceActive = await api("/v1/calls/" + call.id, { token: alice.accessToken });
  assert.equal(aliceActive.status, "active");
  const beforeBobLeaves = await api("/v1/conversations/" + conv.id + "/messages", { token: alice.accessToken });
  assert.equal(
    beforeBobLeaves.messages.filter((m: any) => m.type === "call" && m.body.callId === call.id).length,
    0,
    "a call log waits for the last participant",
  );

  // A reconnect/rejoin restores this participant without accepting an
  // invitation or creating another room.
  const rejoinedViaRoute = await api("/v1/calls/" + call.id + "/rejoin", {
    method: "POST",
    token: alice.accessToken,
  });
  assert.equal(rejoinedViaRoute.id, call.id);
  assert.equal(
    rejoinedViaRoute.participants.find((p: any) => p.userId === alice.user.id)?.state,
    "joined",
    "rejoin restores the participant row in the existing room",
  );

  // Starting again while the other person is still in the room rejoins the
  // same call instead of creating a duplicate or connecting as `left`.
  const rejoined = await api("/v1/calls", {
    token: alice.accessToken,
    body: { conversationId: conv.id, mode: "video" },
  });
  assert.equal(rejoined.id, call.id, "starting again rejoins the open room");
  assert.equal(rejoined.status, "active");
  assert.ok(rejoined.version > aliceLeft.version, "rejoining advances the call version");
  assert.equal(
    rejoined.participants.find((p: any) => p.userId === alice.user.id)?.state,
    "joined",
  );
  const leftAgain = await api("/v1/calls/" + call.id + "/end", { method: "POST", token: alice.accessToken });
  assert.equal(leftAgain.status, "active");

  const ended = await api("/v1/calls/" + call.id + "/end", { method: "POST", token: bob.accessToken });
  assert.equal(ended.status, "ended");
  assert.ok(ended.version > leftAgain.version, "the final hang-up advances the version");
  const afterPresence = await api("/v1/calls/presence", { token: bob.accessToken });
  assert.equal(
    afterPresence.some((p: any) => p.userId === alice.user.id && p.inCall),
    false,
    "the call indicator disappears when the room ends",
  );
  const history = await api("/v1/conversations/" + conv.id + "/messages", { token: alice.accessToken });
  const callLog = history.messages.find((m: any) => m.type === "call" && m.body.callId === call.id);
  assert.ok(callLog, "ending a call leaves a call log message");
  assert.match(callLog.body.text, /^Call Ended · /);

  // A new call after a completed call must be a fresh room, not a stale
  // participant row from the previous session.
  const next = await api("/v1/calls", {
    token: alice.accessToken,
    body: { conversationId: conv.id, mode: "audio" },
  });
  assert.notEqual(next.id, call.id, "a finished call is not reused");
  assert.equal(next.status, "ringing");
  assert.equal(
    next.participants.find((p: any) => p.userId === alice.user.id)?.state,
    "joined",
    "the new caller is joined in the new room",
  );
  assert.equal(
    next.participants.find((p: any) => p.userId === bob.user.id)?.state,
    "invited",
    "the other participant is invited again",
  );
  await api("/v1/calls/" + next.id + "/end", { method: "POST", token: alice.accessToken });

  // Two simultaneous presses (or two devices) must converge on one room.
  const [parallelA, parallelB] = await Promise.all([
    api("/v1/calls", { token: alice.accessToken, body: { conversationId: conv.id, mode: "audio" } }),
    api("/v1/calls", { token: alice.accessToken, body: { conversationId: conv.id, mode: "audio" } }),
  ]);
  assert.equal(parallelA.id, parallelB.id, "concurrent starts share one server room");
  await api("/v1/calls/" + parallelA.id + "/end", { method: "POST", token: alice.accessToken });

  const ice = await api("/v1/calls/ice", { token: alice.accessToken });
  assert.ok(Array.isArray(ice.iceServers));

  const token = await fetch(base + "/v1/calls/" + call.id + "/token", {
    method: "POST",
    headers: { authorization: "Bearer " + alice.accessToken },
  });
  assert.equal(token.status, 400, "the call has already ended");

  // Declining is only an invitation outcome. It must not end the caller's
  // active session, and it must not write a Call Ended log yet.
  const declined = await api("/v1/calls", {
    token: alice.accessToken,
    body: { conversationId: conv.id, mode: "audio" },
  });
  const declineResult = await api("/v1/calls/" + declined.id + "/reject", {
    method: "POST",
    token: bob.accessToken,
  });
  assert.equal(declineResult.status, "active", "a decline keeps the caller's session alive");
  assert.equal(
    declineResult.participants.find((p: any) => p.userId === bob.user.id)?.state,
    "declined",
  );
  const afterDecline = await api("/v1/calls/" + declined.id, { token: alice.accessToken });
  assert.equal(afterDecline.status, "active");
  const declinedHistory = await api("/v1/conversations/" + conv.id + "/messages", { token: alice.accessToken });
  assert.equal(
    declinedHistory.messages.filter((m: any) => m.type === "call" && m.body.callId === declined.id).length,
    0,
    "a declined invitation is not a finished call",
  );
  // The caller remains until they explicitly hang up.
  const callerEndsDeclined = await api("/v1/calls/" + declined.id + "/end", {
    method: "POST",
    token: alice.accessToken,
  });
  assert.equal(callerEndsDeclined.status, "ended");
  const declinedEndedHistory = await api("/v1/conversations/" + conv.id + "/messages", { token: alice.accessToken });
  const declinedLogs = declinedEndedHistory.messages.filter(
    (m: any) => m.type === "call" && m.body.callId === declined.id,
  );
  assert.equal(declinedLogs.length, 1, "the caller's actual hang-up writes one Call Ended log");
  assert.match(declinedLogs[0].body.text, /^Call Ended · /);
  assert.doesNotMatch(declinedLogs[0].body.text, /Missed|Declined/);

  // An unanswered invitation becomes `missed` after the ring window, while
  // the caller remains in an ongoing solo call. The room can still be joined.
  const missed = await api("/v1/calls", {
    token: alice.accessToken,
    body: { conversationId: conv.id, mode: "audio" },
  });
  const { expireRingingInvites } = await import("../src/services/calls.js");
  const expired = await expireRingingInvites(0);
  assert.ok(expired.some((c: any) => c.id === missed.id), "the ringing invitation was expired");
  const afterMiss = await api("/v1/calls/" + missed.id, { token: alice.accessToken });
  assert.equal(afterMiss.status, "active", "a missed invitation leaves the caller in the call");
  assert.equal(
    afterMiss.participants.find((p: any) => p.userId === bob.user.id)?.state,
    "missed",
  );
  const missedHistory = await api("/v1/conversations/" + conv.id + "/messages", { token: alice.accessToken });
  assert.equal(
    missedHistory.messages.filter((m: any) => m.type === "call" && m.body.callId === missed.id).length,
    0,
    "a missed invitation is not a Call Ended event",
  );
  const lateJoin = await api("/v1/calls/" + missed.id + "/accept", {
    method: "POST",
    token: bob.accessToken,
  });
  assert.equal(lateJoin.status, "active");
  assert.equal(
    lateJoin.participants.find((p: any) => p.userId === bob.user.id)?.state,
    "joined",
    "a missed invite can still join the ongoing room",
  );
  await api("/v1/calls/" + missed.id + "/end", { method: "POST", token: alice.accessToken });
  const missedEnded = await api("/v1/calls/" + missed.id + "/end", { method: "POST", token: bob.accessToken });
  assert.equal(missedEnded.status, "ended");

  // Completely closing the app disconnects the participant after the socket
  // grace period, but the room stays rejoinable for a few minutes and writes
  // no Call Ended log until expiry.
  const closing = await api("/v1/calls", {
    token: alice.accessToken,
    body: { conversationId: conv.id, mode: "audio" },
  });
  await api("/v1/calls/" + closing.id + "/accept", { method: "POST", token: bob.accessToken });
  const { disconnectCall, expireDormantCalls } = await import("../src/services/calls.js");
  await disconnectCall(closing.id, alice.user.id);
  const dormant = (await disconnectCall(closing.id, bob.user.id)).call;
  assert.equal(dormant.status, "active", "the last disconnect keeps a dormant room");
  const dormantHistory = await api("/v1/conversations/" + conv.id + "/messages", { token: alice.accessToken });
  assert.equal(
    dormantHistory.messages.filter((m: any) => m.type === "call" && m.body.callId === closing.id).length,
    0,
    "no log is written while the room is dormant",
  );
  const manualRejoin = await api("/v1/calls", {
    token: alice.accessToken,
    body: { conversationId: conv.id, mode: "audio" },
  });
  assert.equal(manualRejoin.id, closing.id, "manual Call rejoins the dormant room");
  await api("/v1/calls/" + closing.id + "/accept", { method: "POST", token: bob.accessToken });
  await api("/v1/calls/" + closing.id + "/end", { method: "POST", token: alice.accessToken });
  const rejoinEnded = await api("/v1/calls/" + closing.id + "/end", { method: "POST", token: bob.accessToken });
  assert.equal(rejoinEnded.status, "ended");
  assert.ok((await expireDormantCalls()) !== null);

  // A caller cancelling a still-ringing call is the last joined participant;
  // that does finish the room and writes one ordinary Call Ended log.
  const cancelled = await api("/v1/calls", {
    token: alice.accessToken,
    body: { conversationId: conv.id, mode: "audio" },
  });
  const cancelledEnd = await api("/v1/calls/" + cancelled.id + "/end", {
    method: "POST",
    token: alice.accessToken,
  });
  assert.equal(cancelledEnd.status, "ended");
  const cancelHistory = await api("/v1/conversations/" + conv.id + "/messages", { token: alice.accessToken });
  assert.equal(
    cancelHistory.messages.filter((m: any) => m.type === "call" && m.body.callId === cancelled.id).length,
    1,
  );
});

test("calls: SFU media join reconciles the participant list", async () => {
  const { config } = await import("../src/config.js");
  const alice = await api("/v1/auth/login", {
    body: { username: prefix + "_alice", password: "password-123", device: device("iPhone-media") },
  });
  const bob = await api("/v1/auth/login", {
    body: { username: prefix + "_bob", password: "password-123", device: device("Pixel-media") },
  });
  const conv = (await api("/v1/conversations", { token: alice.accessToken }))
    .find((c: any) => c.kind === "direct");
  const call = await api("/v1/calls", {
    token: alice.accessToken,
    body: { conversationId: conv.id, mode: "audio" },
  });
  assert.equal(
    call.participants.find((p: any) => p.userId === bob.user.id)?.state,
    "invited",
  );
  // Simulate the SFU reporting Bob's publisher connection up before (or
  // instead of) a REST accept. This is the path that used to leave the caller
  // showing "You're alone in this call" while both media sessions were live.
  const internal = await fetch(base + "/internal/sfu/event", {
    method: "POST",
    headers: {
      "content-type": "application/json",
      "x-veil-sfu-secret": config.sfu.callbackSecret,
    },
    body: JSON.stringify({
      callId: call.id,
      userId: bob.user.id,
      data: { type: "sfu-joined" },
    }),
  });
  assert.equal(internal.status, 204);
  const reconciled = await api("/v1/calls/" + call.id, { token: alice.accessToken });
  assert.equal(reconciled.status, "active", "a media join activates the room");
  assert.equal(
    reconciled.participants.find((p: any) => p.userId === bob.user.id)?.state,
    "joined",
    "the SFU join callback marks the participant joined",
  );
  assert.equal(
    reconciled.participants.filter((p: any) => p.state === "joined").length,
    2,
    "both participants are joined in the same server room",
  );
  const presence = await api("/v1/calls/presence", { token: bob.accessToken });
  assert.ok(
    presence.some((p: any) => p.userId === alice.user.id && p.callId === call.id),
    "the caller's live call is visible to the peer",
  );
  await api("/v1/calls/" + call.id + "/end", { method: "POST", token: alice.accessToken });
  const ended = await api("/v1/calls/" + call.id + "/end", { method: "POST", token: bob.accessToken });
  assert.equal(ended.status, "ended");
});

test("calls: ongoing state reaches every device and every conversation member", async () => {
  const alice = await api("/v1/auth/login", {
    body: { username: prefix + "_alice", password: "password-123", device: device("iPhone5") },
  });
  const aliceSecond = await api("/v1/auth/login", {
    body: { username: prefix + "_alice", password: "password-123", device: device("iPad5") },
  });
  const bob = await api("/v1/auth/login", {
    body: { username: prefix + "_bob", password: "password-123", device: device("Pixel5") },
  });
  const conv = (await api("/v1/conversations", { token: alice.accessToken }))
    .find((c: any) => c.kind === "direct");

  const secondFrames: any[] = [];
  const secondWs = new WebSocket(base.replace("http", "ws") + "/v1/ws?token=" + aliceSecond.accessToken);
  secondWs.on("message", (raw) => secondFrames.push(JSON.parse(raw.toString())));
  await once(secondWs, "open");
  await waitFor(() => secondFrames.some((f) => f.t === "ready"), 5000, "second device ready");

  const call = await api("/v1/calls", {
    token: alice.accessToken,
    body: { conversationId: conv.id, mode: "audio" },
  });
  await waitFor(
    () => secondFrames.some((f) => f.t === "call.state" && f.call.id === call.id && f.call.status === "ringing"),
    5000,
    "call.state on the caller's second device",
  );

  const secondActive = await api("/v1/calls/active", { token: aliceSecond.accessToken });
  assert.ok(secondActive.some((c: any) => c.id === call.id), "the second device sees the live room");

  const joined = await api("/v1/calls", {
    token: aliceSecond.accessToken,
    body: { conversationId: conv.id, mode: "audio" },
  });
  assert.equal(joined.id, call.id, "the second device joins the existing room instead of creating one");

  const rejected = await api("/v1/calls/" + call.id + "/reject", {
    method: "POST",
    token: bob.accessToken,
  });
  assert.equal(rejected.status, "active", "a decline leaves the room live for everyone else");
  const bobActive = await api("/v1/calls/active", { token: bob.accessToken });
  assert.ok(
    bobActive.some((c: any) => c.id === call.id),
    "a member who declined can still see the ongoing call card",
  );

  const ended = await api("/v1/calls/" + call.id + "/end", {
    method: "POST",
    token: alice.accessToken,
  });
  assert.equal(ended.status, "ended");
  await waitFor(
    () => secondFrames.some((f) => f.t === "call.state" && f.call.id === call.id && f.call.status === "ended"),
    5000,
    "ended state on the caller's second device",
  );
  const bobAfter = await api("/v1/calls/active", { token: bob.accessToken });
  assert.equal(bobAfter.some((c: any) => c.id === call.id), false, "the live card disappears at the real end");
  secondWs.close();
});

test("archive: messages move to Telegram and hydrate transparently", async () => {
  const { q, one } = await import("../src/db/index.js");
  const { archiveConversation, archiveStats } = await import("../src/services/archive.js");
  const { listMessages } = await import("../src/services/messages.js");

  const alice = await api("/v1/auth/login", {
    body: { username: prefix + "_alice", password: "password-123", device: device("iPhone5") },
  });
  const bob = await api("/v1/auth/login", {
    body: { username: prefix + "_bob", password: "password-123", device: device("Pixel5") },
  });
  const conv = (await api("/v1/conversations", { token: alice.accessToken })).find((c: any) => c.kind === "direct");

  // Cold messages: 90 days old.
  const ids: string[] = [];
  for (let i = 0; i < 3; i += 1) {
    const row = await one<{ id: string; seq: string }>(
      "insert into messages (conversation_id, sender_id, client_id, type, body, created_at) " +
        "values ($1,$2,$3,'text',$4::jsonb, now() - interval '90 days') returning id, seq",
      [conv.id, alice.user.id, "cold-" + i + "-" + randomUUID(), JSON.stringify({ text: "cold message " + i })],
    );
    ids.push(row!.id);
  }

  const before = await archiveStats(conv.id);
  assert.equal(before.pendingMessages, 3, "pending counts messages past the retention window");

  const result = await archiveConversation(conv.id);
  assert.ok(result);
  assert.equal(result!.archived, 3);
  assert.ok(result!.bytes > 0);
  const segmentUploads = fakeTelegram.uploads.filter((b) => b[0] === 0x1f && b[1] === 0x8b);
  assert.equal(segmentUploads.length, 1, "one segment upload");

  // Segment bytes are a real gzipped JSON archive.
  const payload = JSON.parse(gunzipSync(segmentUploads[0]!).toString("utf8"));
  assert.equal(payload.v, 1);
  assert.equal(payload.messages.length, 3);
  assert.equal(payload.messages[0].body.text, "cold message 0");

  const tombstoned = await q<any>("select body, archived_at, archive_segment_id from messages where id = any($1::uuid[])", [ids]);
  for (const row of tombstoned) {
    assert.equal(row.body.archived, true);
    assert.ok(row.archived_at);
    assert.ok(row.archive_segment_id);
  }

  const stats = await archiveStats(conv.id);
  assert.equal(stats.archivedMessages, 3);
  assert.equal(stats.segments, 1);

  // History reads transparently rehydrate from Telegram.
  const history = await listMessages({ userId: bob.user.id, conversationId: conv.id, limit: 10 });
  const cold = history.messages.filter((m) => m.body.text?.startsWith("cold message"));
  assert.equal(cold.length, 3);
  assert.ok(cold.every((m) => m.archived === true));

  // Second sweep is a no-op for already archived messages.
  const second = await archiveConversation(conv.id);
  assert.equal(second!.archived, 0);
});

test("servers: default workspace, channels, unread and scoped search", async () => {
  const user = await api("/v1/auth/register", {
    body: { username: prefix + "_srv", password: "password-123", displayName: "Server User", device: device("Browser") },
  });
  const servers = await api("/v1/servers", { token: user.accessToken });
  assert.equal(servers.length, 1);
  assert.equal(servers[0].name, "Veil");
  assert.equal(servers[0].isDefault, true);
  assert.deepEqual(servers[0].channels.map((c: any) => c.name), ["general", "random", "media"]);

  const general = servers[0].channels.find((c: any) => c.name === "general");
  const conversations = await api("/v1/conversations", { token: user.accessToken });
  assert.ok(conversations.some((c: any) => c.id === general.conversationId), "default channel is a real conversation");

  const needle = "needle_" + prefix;
  const sent = await api("/v1/conversations/" + general.conversationId + "/messages", {
    token: user.accessToken,
    body: { clientId: randomUUID(), type: "text", body: { text: needle } },
  });
  const hits = await api("/v1/search?q=" + needle, { token: user.accessToken });
  assert.equal(hits.length, 1);
  assert.equal(hits[0].id, sent.message.id);
  assert.equal(hits[0].channelName, "general");
  assert.equal(hits[0].serverName, "Veil");

  const stranger = await api("/v1/auth/register", {
    body: { username: prefix + "_stranger", password: "password-123", displayName: "Stranger", device: device("Browser") },
  });
  const hidden = await api("/v1/search?q=" + needle, { token: stranger.accessToken });
  assert.equal(hidden.length, 0, "search is scoped to the caller's memberships");

  const joined = await api("/v1/servers", { token: stranger.accessToken });
  let joinedGeneral = joined[0].channels.find((c: any) => c.name === "general");
  assert.equal(joinedGeneral.unreadCount, 0, "new members do not inherit a backlog of unread badges");

  await api("/v1/conversations/" + general.conversationId + "/messages", {
    token: user.accessToken,
    body: { clientId: randomUUID(), type: "text", body: { text: "after join" } },
  });
  const refreshed = await api("/v1/servers", { token: stranger.accessToken });
  joinedGeneral = refreshed[0].channels.find((c: any) => c.name === "general");
  assert.equal(joinedGeneral.unreadCount, 1, "new channel activity becomes unread");
});

test("safety: rejects bad input and unknown routes", async () => {
  const bad = await fetch(base + "/v1/auth/register", {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: JSON.stringify({ username: "X", password: "short", displayName: "", device: { id: "1", name: "", platform: "ios" } }),
  });
  assert.equal(bad.status, 400);
  const body: any = await bad.json();
  assert.equal(body.error.code, "bad_request");

  const noAuth = await fetch(base + "/v1/conversations");
  assert.equal(noAuth.status, 401);

  const notFound = await fetch(base + "/v1/nope", { headers: { authorization: "Bearer nope" } });
  assert.equal(notFound.status, 404);
});


test("push: a REST message creates a high-importance FCM notification", async () => {
  const alice = await api("/v1/auth/register", {
    body: { username: prefix + "_pusha", password: "password-123", displayName: "Alice", device: device("iPhone") },
  });
  const bob = await api("/v1/auth/register", {
    body: { username: prefix + "_pushb", password: "password-123", displayName: "Bob", device: device("Pixel") },
  });
  const conv = await api("/v1/conversations", {
    token: alice.accessToken,
    body: { kind: "direct", memberIds: [bob.user.id] },
  });

  const token = "fake-fcm-" + randomUUID();
  await q(
    "insert into push_tokens (token, user_id, device_id, platform) values ($1,$2,$3,$4)",
    [token, bob.user.id, bob.deviceId, "android"],
  );

  const { privateKey } = generateKeyPairSync("rsa", {
    modulusLength: 2048,
    privateKeyEncoding: { type: "pkcs8", format: "pem" },
    publicKeyEncoding: { type: "spki", format: "pem" },
  });
  const previous = process.env.FCM_SERVICE_ACCOUNT_JSON;
  process.env.FCM_SERVICE_ACCOUNT_JSON = JSON.stringify({
    project_id: "veil-test",
    client_email: "push@example.test",
    private_key: privateKey,
    token_uri: "https://oauth2.googleapis.com/token",
  });

  const realFetch = globalThis.fetch;
  const sent: any[] = [];
  globalThis.fetch = (async (input: any, init?: any) => {
    const url = typeof input === "string" ? input : input instanceof URL ? input.toString() : input.url;
    if (url.includes("oauth2.googleapis.com/token")) {
      return new Response(JSON.stringify({ access_token: "test-token", expires_in: 3600 }), { status: 200 });
    }
    if (url.includes("/messages:send")) {
      sent.push(JSON.parse(String(init?.body ?? "{}")));
      return new Response(JSON.stringify({ name: "projects/veil-test/messages/1" }), { status: 200 });
    }
    return realFetch(input, init);
  }) as typeof fetch;

  try {
    const message = await api("/v1/conversations/" + conv.id + "/messages", {
      token: alice.accessToken,
      body: { clientId: randomUUID(), type: "text", body: { text: "hello push" } },
    });
    await waitFor(() => sent.length === 1, 6000, "FCM send");
    const payload = sent[0].message;
    assert.equal(payload.token, token);
    assert.equal(payload.data.conversationId, conv.id);
    assert.equal(payload.data.messageId, message.message.id);
    assert.equal(payload.data.title, "Alice");
    assert.equal(payload.data.body, "hello push");
    // Message pushes are data-only so the Android service can attach an inline
    // reply action. Calls keep a system notification payload for ringing.
    assert.equal(payload.notification, undefined);
    assert.equal(payload.android.notification, undefined);
    assert.equal(payload.android.priority, "HIGH");
  } finally {
    globalThis.fetch = realFetch;
    if (previous === undefined) delete process.env.FCM_SERVICE_ACCOUNT_JSON;
    else process.env.FCM_SERVICE_ACCOUNT_JSON = previous;
    await q("delete from push_tokens where token = $1", [token]).catch(() => undefined);
  }
});
