import { config } from "../config.js";
import { q } from "../db/index.js";

type ExpoMessage = {
  to: string;
  title: string;
  body: string;
  data?: Record<string, unknown>;
  sound?: "default";
  badge?: number;
};

/**
 * Best-effort push notifications. Failures never break message delivery.
 */
export async function sendPush(
  userIds: string[],
  payload: { title: string; body: string; data?: Record<string, unknown> },
): Promise<void> {
  if (!userIds.length) return;
  try {
    const rows = await q<{ token: string }>(
      "select token from push_tokens where user_id = any($1::uuid[])",
      [userIds],
    );
    if (!rows.length) return;

    // User-supplied notification relays (ntfy, Bark, similar) work even when
    // the native app is force-quit, so they do not depend on APNs/FCM.
    const relays = rows.filter((row) => /^https?:\/\//i.test(row.token));
    await Promise.all(relays.slice(0, 20).map((row) => sendRelay(row.token, payload)));

    if (!config.expoPushEnabled) return;
    const messages: ExpoMessage[] = rows
      .filter((row) => !/^https?:\/\//i.test(row.token))
      .slice(0, 100)
      .map((r) => ({
        to: r.token,
        title: payload.title.slice(0, 120),
        body: payload.body.slice(0, 200),
        data: payload.data,
        sound: "default",
      }));
    if (!messages.length) return;
    const res = await fetch("https://exp.host/--/api/v2/push/send", {
      method: "POST",
      headers: { "content-type": "application/json", accept: "application/json" },
      body: JSON.stringify(messages),
    });
    if (!res.ok) console.error("[push] Expo returned", res.status);
  } catch (err) {
    console.error("[push] failed", (err as Error).message);
  }
}

async function sendRelay(
  url: string,
  payload: { title: string; body: string },
): Promise<void> {
  const title = payload.title.slice(0, 120);
  const body = payload.body.slice(0, 400);
  try {
    if (/bark/i.test(url)) {
      const target = url.replace(/\/$/, "") + "/" + encodeURIComponent(title) + "/" + encodeURIComponent(body);
      const res = await fetch(target, { method: "GET" });
      if (!res.ok) console.error("[push] Bark returned", res.status);
      return;
    }
    // ntfy and compatible relays: POST body + Title header.
    const res = await fetch(url, {
      method: "POST",
      headers: { Title: title, Priority: "default", Tags: "speech_balloon" },
      body,
    });
    if (!res.ok) console.error("[push] relay returned", res.status);
  } catch (err) {
    console.error("[push] relay failed", (err as Error).message);
  }
}
