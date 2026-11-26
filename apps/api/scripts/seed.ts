import { closeDb } from "../src/db/index.js";
import { registerUser } from "../src/auth/service.js";
import { createConversation, listConversations } from "../src/services/conversations.js";
import { sendMessage } from "../src/services/messages.js";
import { randomUUID } from "node:crypto";

const suffix = Math.random().toString(36).slice(2, 6);
const password = "veil-demo-123";

async function makeUser(name: string) {
  return registerUser(
    {
      username: name + "_" + suffix,
      password,
      displayName: name.charAt(0).toUpperCase() + name.slice(1) + " Demo",
      device: { id: randomUUID(), name: "Seed device", platform: "ios" },
    },
    "127.0.0.1",
    "seed-script",
  );
}

const alice = await makeUser("alice");
const bob = await makeUser("bob");
const conv = await createConversation(alice.user.id, {
  kind: "direct",
  memberIds: [bob.user.id],
  retentionDays: null,
});

const lines = [
  "Hey! This is Veil.",
  "Messages stream over WebSockets, calls go through the Pion SFU.",
  "Old messages get archived to Telegram automatically.",
];
for (const text of lines) {
  await sendMessage({
    userId: alice.user.id,
    conversationId: conv.id,
    clientId: randomUUID(),
    type: "text",
    body: { text },
  });
}

console.log(JSON.stringify({
  password,
  alice: { username: alice.user.username, token: alice.accessToken, id: alice.user.id },
  bob: { username: bob.user.username, token: bob.accessToken, id: bob.user.id },
  conversationId: conv.id,
  conversations: (await listConversations(alice.user.id)).length,
}, null, 2));

await closeDb();
