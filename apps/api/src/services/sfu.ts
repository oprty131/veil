import { config, sfuEnabled } from "../config.js";
import { badRequest, unavailable } from "../errors.js";

/**
 * Send one client signal to the Pion SFU over HTTPS. The SFU is deliberately
 * not a WebSocket server: Instabox owns the only public realtime socket.
 */
export async function sendSfuSignal(
  callId: string,
  userId: string,
  data: Record<string, unknown>,
  timeoutMs = 8_000,
): Promise<void> {
  if (!sfuEnabled()) throw badRequest("The SFU is not configured");
  let response: Response;
  try {
    response = await fetch(config.sfu.url, {
      method: "POST",
      headers: {
        "content-type": "application/json",
        "x-veil-sfu-secret": config.sfu.sharedSecret,
      },
      body: JSON.stringify({ callId, userId, data }),
      signal: AbortSignal.timeout(timeoutMs),
    });
  } catch (err) {
    console.error("[sfu] signal request failed", (err as Error).message);
    throw unavailable("Call media server is unavailable");
  }
  if (!response.ok) {
    const body = await response.text().catch(() => "");
    console.error("[sfu] signal rejected", response.status, body.slice(0, 300));
    throw unavailable("Call media server rejected the signal");
  }
  await response.body?.cancel().catch(() => undefined);
}
