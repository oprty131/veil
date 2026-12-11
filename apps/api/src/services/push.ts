import { createSign } from "node:crypto";
import { readFileSync } from "node:fs";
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
  payload: {
    title: string;
    body: string;
    data?: Record<string, unknown>;
    /** Android channel. Calls use a dedicated ringing channel. */
    channel?: string;
  },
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

    const native = rows
      .filter((row) => !/^https?:\/\//i.test(row.token) && !row.token.startsWith("ExponentPushToken"))
      .slice(0, 500);
    await Promise.all(native.map((row) => sendFcm(row.token, payload)));

    if (!config.expoPushEnabled) return;
    const messages: ExpoMessage[] = rows
      .filter((row) => row.token.startsWith("ExponentPushToken["))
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


type ServiceAccount = {
  project_id: string;
  client_email: string;
  private_key: string;
  token_uri: string;
};

let fcmAccount: ServiceAccount | null | undefined;
let fcmToken: { value: string; expires: number } | null = null;
let fcmWarned = false;

function loadFcmAccount(): ServiceAccount | null {
  if (fcmAccount !== undefined) return fcmAccount;
  fcmAccount = null;
  const raw = process.env.FCM_SERVICE_ACCOUNT_JSON;
  if (raw) {
    try {
      const value = raw.trim().startsWith("{") ? JSON.parse(raw) : JSON.parse(readFileSync(raw, "utf8"));
      if (value.project_id && value.client_email && value.private_key && value.token_uri) {
        fcmAccount = value as ServiceAccount;
      }
    } catch (err) {
      console.error("[push] FCM service account is invalid", (err as Error).message);
    }
  }
  return fcmAccount;
}

async function fcmAccessToken(): Promise<{ token: string; project: string } | null> {
  const account = loadFcmAccount();
  if (!account) {
    if (!fcmWarned) {
      fcmWarned = true;
      console.error("[push] FCM_SERVICE_ACCOUNT_JSON is not configured; Android FCM disabled");
    }
    return null;
  }
  if (fcmToken && fcmToken.expires > Date.now() + 60_000) {
    return { token: fcmToken.value, project: account.project_id };
  }
  const now = Math.floor(Date.now() / 1000);
  const header = Buffer.from(JSON.stringify({ alg: "RS256", typ: "JWT" })).toString("base64url");
  const claims = Buffer.from(JSON.stringify({
    iss: account.client_email,
    scope: "https://www.googleapis.com/auth/firebase.messaging",
    aud: account.token_uri,
    iat: now,
    exp: now + 3600,
  })).toString("base64url");
  const signer = createSign("RSA-SHA256");
  signer.update(`${header}.${claims}`);
  const signature = signer.sign(account.private_key).toString("base64url");
  const assertion = `${header}.${claims}.${signature}`;
  const response = await fetch(account.token_uri, {
    method: "POST",
    headers: { "content-type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({
      grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer",
      assertion,
    }),
  });
  if (!response.ok) {
    console.error("[push] FCM token exchange failed", response.status, await response.text());
    return null;
  }
  const body = (await response.json()) as { access_token: string; expires_in: number };
  fcmToken = { value: body.access_token, expires: Date.now() + body.expires_in * 1000 };
  return { token: body.access_token, project: account.project_id };
}

async function sendFcm(
  token: string,
  payload: {
    title: string;
    body: string;
    data?: Record<string, unknown>;
    channel?: string;
  },
): Promise<void> {
  const auth = await fcmAccessToken();
  if (!auth) return;
  try {
    const data: Record<string, string> = {};
    for (const [key, value] of Object.entries(payload.data ?? {})) {
      if (value !== undefined && value !== null) data[key] = String(value);
    }
    data.title = payload.title.slice(0, 120);
    data.body = payload.body.slice(0, 400);
    const channel = payload.channel === "calls-v2" ? "calls-v2" : "messages-v2";
    const tag = data.callId || data.messageId || `${channel}-${Date.now()}`;
    const response = await fetch(
      `https://fcm.googleapis.com/v1/projects/${auth.project}/messages:send`,
      {
        method: "POST",
        headers: {
          authorization: `Bearer ${auth.token}`,
          "content-type": "application/json",
        },
        body: JSON.stringify({
          message: {
            // Messages are data-only so VeilMessagingService can build one
            // rich notification with an inline reply action. Calls keep a
            // notification payload because ringing must survive a suspended
            // process and does not need remote input.
            token,
            data,
            ...(channel === "calls-v2"
              ? {
                  notification: {
                    title: payload.title.slice(0, 120),
                    body: payload.body.slice(0, 400),
                  },
                  android: {
                    priority: "HIGH",
                    ttl: "3600s",
                    notification: {
                      channel_id: channel,
                      tag,
                      click_action: "app.veil.OPEN_CONVERSATION",
                      icon: "ic_stat_veil",
                      sound: "default",
                    },
                  },
                }
              : {
                  android: {
                    priority: "HIGH",
                    // A phone can sit in Doze or a restricted standby bucket
                    // for hours. FCM's four-week maximum gives a data-only
                    // message a chance to arrive when the device wakes up.
                    ttl: "2419200s",
                  },
                }),
          },
        }),
      },
    );
    if (!response.ok) {
      const detail = await response.text();
      // FCM v1 reports a token that belongs to a removed/reinstalled app as
      // 400 "not a valid FCM registration token" (older APIs used 404
      // NotRegistered). Drop it so the next app launch registers a fresh one
      // instead of every push failing forever.
      if ((response.status === 404 || response.status === 400 || response.status === 403) &&
          (detail.includes("NotRegistered") ||
           detail.includes("UNREGISTERED") ||
           detail.includes("SENDER_ID_MISMATCH") ||
           detail.toLowerCase().includes("not a valid fcm registration token"))) {
        await q("delete from push_tokens where token = $1", [token]).catch(() => undefined);
      }
      console.error("[push] FCM returned", response.status, detail);
    }
  } catch (err) {
    console.error("[push] FCM failed", (err as Error).message);
  }
}
