import { WebSocket } from "ws";
import { randomUUID } from "node:crypto";

const BASE = "http://127.0.0.1:8082";
const sfx = Math.random().toString(36).slice(2, 7);

async function api(path, { method = "GET", token, body, raw } = {}) {
  const res = await fetch(BASE + path, {
    method,
    headers: {
      ...(token ? { authorization: "Bearer " + token } : {}),
      ...(body ? { "content-type": "application/json" } : {}),
    },
    body: body ? JSON.stringify(body) : raw,
  });
  const text = await res.text();
  let data; try { data = JSON.parse(text); } catch { data = text; }
  if (!res.ok) throw new Error(path + " " + res.status + " " + text);
  return data;
}

function device(name) { return { id: randomUUID(), name, platform: "ios" }; }

const alice = await api("/v1/auth/register", { method: "POST", body: { username: "alice_" + sfx, password: "password-123", displayName: "Alice", device: device("iPhone") } });
const bob = await api("/v1/auth/register", { method: "POST", body: { username: "bob_" + sfx, password: "password-123", displayName: "Bob", device: device("Pixel") } });
console.log("register ok", alice.user.username, bob.user.username);

const me = await api("/v1/users/me", { token: alice.accessToken });
console.log("me ok", me.username);

const conv = await api("/v1/conversations", { method: "POST", token: alice.accessToken, body: { kind: "direct", memberIds: [bob.user.id] } });
console.log("conversation", conv.id, "members", conv.members.length);

const ws = new WebSocket(BASE.replace("http", "ws") + "/v1/ws?token=" + bob.accessToken);
const frames = [];
ws.on("message", (d) => frames.push(JSON.parse(d.toString())));
await new Promise((resolve, reject) => { ws.on("open", resolve); ws.on("error", reject); });
await new Promise((r) => setTimeout(r, 500));
console.log("bob ws frames", frames.map(f => f.t));

const sent = await api("/v1/conversations/" + conv.id + "/messages", {
  method: "POST", token: alice.accessToken,
  body: { clientId: "c-" + randomUUID(), type: "text", body: { text: "hello from smoke" } },
});
console.log("sent", sent.message.seq, sent.created);

await new Promise((r) => setTimeout(r, 700));
const newMsg = frames.find(f => f.t === "message.new");
console.log("bob received", newMsg?.message?.body?.text);

ws.send(JSON.stringify({ t: "typing", conversationId: conv.id, state: "start" }));
ws.send(JSON.stringify({ t: "read", conversationId: conv.id, upToSeq: sent.message.seq }));
await new Promise((r) => setTimeout(r, 500));

const list = await api("/v1/conversations/" + conv.id + "/messages?limit=10", { token: alice.accessToken });
console.log("history", list.messages.length, "hasMore", list.hasMore);

const call = await api("/v1/calls", { method: "POST", token: alice.accessToken, body: { conversationId: conv.id, mode: "video" } });
console.log("call", call.status, call.provider);
const accepted = await api("/v1/calls/" + call.id + "/accept", { method: "POST", token: bob.accessToken });
console.log("call accepted", accepted.status);
const ended = await api("/v1/calls/" + call.id + "/end", { method: "POST", token: alice.accessToken });
console.log("call ended", ended.status);

const convs = await api("/v1/conversations", { token: bob.accessToken });
console.log("bob convs", convs.length, "unread", convs[0]?.unreadCount);
const stats = await api("/v1/conversations/" + conv.id + "/archive/stats", { token: alice.accessToken });
console.log("archive stats", JSON.stringify(stats));
ws.close();
console.log("SMOKE_OK");
process.exit(0);
