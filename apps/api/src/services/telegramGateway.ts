import { createReadStream } from "node:fs";
import http from "node:http";
import https from "node:https";
import { config, telegramGatewayEnabled } from "../config.js";

export type TelegramGatewayUpload = {
  botId: number;
  messageId: number;
};

/**
 * Upload an already-spooled file to the Oracle MTProto gateway. The gateway
 * owns bot selection and returns the channel message that now stores the bytes.
 * Nothing is retained on the API host after this call.
 */
export async function uploadToTelegramGateway(input: {
  path: string;
  filename: string;
  mime: string;
  bytes: number;
  attachmentId: string;
}): Promise<TelegramGatewayUpload> {
  if (!telegramGatewayEnabled()) throw new Error("Telegram gateway is not configured");
  const target = new URL(config.telegramGateway.url + "/internal/upload");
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
        timeout: 30 * 60 * 1000,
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