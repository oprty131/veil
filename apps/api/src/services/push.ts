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
  if (!config.expoPushEnabled || !userIds.length) return;
  try {
    const rows = await q<{ token: string }>(
      "select token from push_tokens where user_id = any($1::uuid[])",
      [userIds],
    );
    if (!rows.length) return;
    const messages: ExpoMessage[] = rows.slice(0, 100).map((r) => ({
      to: r.token,
      title: payload.title.slice(0, 120),
      body: payload.body.slice(0, 200),
      data: payload.data,
      sound: "default",
    }));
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
