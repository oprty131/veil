import { createReadStream } from "node:fs";
import http from "node:http";
import https from "node:https";
import { config, telegramGatewayEnabled } from "../config.js";

export type TelegramGatewayUpload = {
  botId: number;
  messageId: number;
};

/**
 * Upload an already-spooled file to the MTProto gateway. The gateway owns bot
 * selection and returns the channel message that now stores the bytes.
 *
 * A nearby gateway (same host/region as the API) avoids the old double upload
 * across the public internet. If it is unavailable, the Oracle gateway remains
 * a safety net; both use the same bot accounts and storage keys.
 */
export async function uploadToTelegramGateway(input: {
  path: string;
  filename: string;
  mime: string;
  bytes: number;
  attachmentId: string;
}): Promise<TelegramGatewayUpload> {
  if (!telegramGatewayEnabled()) throw new Error("Telegram gateway is not configured");
  const targets = [config.telegramGateway.url, config.telegramGateway.fallbackUrl]
    .filter((value, index, all) => Boolean(value) && all.indexOf(value) === index);
  const errors: string[] = [];
  for (const base of targets) {
    try {
      return await uploadOnce(base, input);
    } catch (error) {
      const message = error instanceof Error ? error.message : String(error);
      console.warn("[media] Telegram gateway upload failed; trying next endpoint", base, message);
      errors.push(base + ": " + message);
    }
  }
  throw new Error("Telegram gateway upload failed: " + errors.join("; "));
}

function uploadOnce(base: string, input: {
  path: string;
  filename: string;
  mime: string;
  bytes: number;
  attachmentId: string;
}): Promise<TelegramGatewayUpload> {
  const target = new URL(base + "/internal/upload");
  const transport = target.protocol === "https:" ? https : http;
  const filename = Buffer.from(input.filename, "utf8").toString("base64url");

  return new Promise<TelegramGatewayUpload>((resolve, reject) => {
    const request = transport.request(
      target,
      {
        method: "POST",
        headers: {
          "x-veil-origin-secret": config.telegramGateway.secret,
          "x-veil-filename-b64": filename,
          "x-veil-mime": input.mime,
          "x-veil-attachment-id": input.attachmentId,
          "content-length": String(input.bytes),
        },
        timeout: 2 * 60 * 60 * 1000,
      },
      (response) => {
        const chunks: Buffer[] = [];
        response.on("data", (chunk: Buffer) => {
          if (Buffer.concat(chunks).length < 64 * 1024) chunks.push(chunk);
        });
        response.on("end", () => {
          const body = Buffer.concat(chunks).toString("utf8");
          if (response.statusCode !== 200) {
            reject(new Error("Telegram gateway upload failed: " + response.statusCode + " " + body.slice(0, 200)));
            return;
          }
          try {
            const parsed = JSON.parse(body) as { botId?: unknown; messageId?: unknown };
            const botId = Number(parsed.botId);
            const messageId = Number(parsed.messageId);
            if (!Number.isSafeInteger(botId) || !Number.isSafeInteger(messageId)) {
              throw new Error("invalid gateway response");
            }
            resolve({ botId, messageId });
          } catch (err) {
            reject(err instanceof Error ? err : new Error(String(err)));
          }
        });
      },
    );
    request.on("timeout", () => request.destroy(new Error("Telegram gateway upload timed out")));
    request.on("error", reject);
    const stream = createReadStream(input.path);
    stream.on("error", (err) => request.destroy(err));
    stream.pipe(request);
  });
}
