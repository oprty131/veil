import { Blob } from "node:buffer";
import { config, telegramEnabled } from "../config.js";

export type TelegramDocument = {
  messageId: number;
  fileId: string;
  chatId: string;
  bytes: number;
};

type TelegramResponse<T> = { ok: true; result: T } | { ok: false; error_code: number; description: string };

const sleep = (ms: number) => new Promise((resolve) => setTimeout(resolve, ms));

function apiUrl(method: string): string {
  return config.telegram.apiBase + "/bot" + config.telegram.botToken + "/" + method;
}

async function call<T>(method: string, init: RequestInit, attempt = 0): Promise<T> {
  const res = await fetch(apiUrl(method), init);
  const text = await res.text();
  let parsed: TelegramResponse<T>;
  try {
    parsed = JSON.parse(text) as TelegramResponse<T>;
  } catch {
    throw new Error("Telegram " + method + " returned non-JSON (" + res.status + "): " + text.slice(0, 200));
  }
  if (!parsed.ok) {
    if (parsed.error_code === 429 && attempt < 3) {
      const retryAfter = Number((parsed as unknown as { parameters?: { retry_after?: number } }).parameters?.retry_after ?? 2);
      await sleep(Math.min(retryAfter, 30) * 1000);
      return call<T>(method, init, attempt + 1);
    }
    throw new Error("Telegram " + method + " failed: " + parsed.description);
  }
  return parsed.result;
}

/** Upload a gzipped archive segment or a media file as a Telegram document. */
export async function sendDocument(input: {
  filename: string;
  bytes: Uint8Array;
  mime: string;
  caption: string;
}): Promise<TelegramDocument> {
  if (!telegramEnabled()) throw new Error("Telegram archival is not configured");
  const form = new FormData();
  form.set("chat_id", config.telegram.chatId);
  form.set("caption", input.caption.slice(0, 1024));
  form.set("disable_notification", "true");
  form.set("document", new Blob([input.bytes], { type: input.mime }), input.filename);

  const result = await call<{
    message_id: number;
    chat: { id: number };
    document?: { file_id: string; file_size?: number };
  }>("sendDocument", { method: "POST", body: form });

  if (!result.document?.file_id) throw new Error("Telegram upload returned no file_id");
  return {
    messageId: result.message_id,
    fileId: result.document.file_id,
    chatId: String(result.chat.id),
    bytes: result.document.file_size ?? input.bytes.byteLength,
  };
}

export async function downloadFile(fileId: string): Promise<Buffer> {
  if (!telegramEnabled()) throw new Error("Telegram archival is not configured");
  const file = await call<{ file_path?: string; file_size?: number }>(
    "getFile?file_id=" + encodeURIComponent(fileId),
    { method: "GET" },
  );
  if (!file.file_path) throw new Error("Telegram getFile returned no path");
  const url = config.telegram.apiBase + "/file/bot" + config.telegram.botToken + "/" + file.file_path;
  const res = await fetch(url);
  if (!res.ok) throw new Error("Telegram file download failed: " + res.status);
  return Buffer.from(await res.arrayBuffer());
}

export async function checkTelegram(): Promise<{ ok: boolean; bot?: string; error?: string }> {
  if (!telegramEnabled()) return { ok: false, error: "not configured" };
  try {
    const me = await call<{ username?: string; id: number }>("getMe", { method: "GET" });
    return { ok: true, bot: me.username ?? String(me.id) };
  } catch (err) {
    return { ok: false, error: (err as Error).message };
  }
}
