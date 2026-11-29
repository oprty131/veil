import { createHmac, randomUUID } from "node:crypto";
import { Readable } from "node:stream";
import type { FastifyInstance, FastifyReply } from "fastify";
import { readFileSync } from "node:fs";
import { z } from "zod";
import type { Cache } from "../cache.js";
import { config } from "../config.js";
import { one } from "../db/index.js";
import { forbidden, notFound, unavailable } from "../errors.js";
import { makeAuthenticate } from "../http/auth.js";
import { mirrorAttachmentToTelegram, storeUpload, type DownloadAttachment } from "../services/media.js";
import { deliverAttachment } from "../services/mediaDelivery.js";
import { verifySignedMediaUrl } from "../services/signedMedia.js";

export function registerMediaRoutes(app: FastifyInstance, deps: { cache: Cache }): void {
  const authenticate = makeAuthenticate({ cache: deps.cache });

  // Public signed-read proxy. The media Worker and Telegram gateway share the
  // same HMAC query signature. Proxying through the API host uses the local
  // gateway (on the same machine); the Oracle fallback is slow for video seek.
  app.route({
    method: ["GET", "HEAD"],
    url: "/m/:id",
    handler: async (req, reply: FastifyReply) => {
      const { id } = z.object({ id: z.string() }).parse(req.params);
      const url = new URL(req.url, "http://localhost");
      const signed = verifySignedMediaUrl(id, url.searchParams);
      if (!signed || !signed.storageKey.startsWith("tg:")) throw notFound("Attachment not found");
      const bases = [config.telegramGateway.url, config.telegramGateway.fallbackUrl].filter(Boolean);
      if (!bases.length) throw unavailable("Media gateway is not configured");
      let lastStatus = 0;
      for (const base of bases) {
        try {
          const headers: Record<string, string> = {};
          if (config.telegramGateway.secret) headers["x-veil-origin-secret"] = config.telegramGateway.secret;
          const range = req.headers.range;
          if (typeof range === "string" && range) headers.range = range;
          const upstream = await fetch(base.replace(/\/+$/, "") + "/m/" + encodeURIComponent(id) + url.search, {
            method: req.method,
            headers,
          });
          lastStatus = upstream.status;
          if (upstream.status >= 500) {
            await upstream.body?.cancel().catch(() => undefined);
            continue;
          }
          for (const name of [
            "content-type",
            "content-length",
            "content-range",
            "accept-ranges",
            "content-disposition",
            "etag",
            "last-modified",
            "cache-control",
            "x-content-type-options",
          ]) {
            const value = upstream.headers.get(name);
            if (value) reply.header(name, value);
          }
          reply.code(upstream.status);
          if (req.method === "HEAD" || !upstream.body) return reply.send();
          return reply.send(Readable.fromWeb(upstream.body as never));
        } catch {
          continue;
        }
      }
      throw unavailable("Media is temporarily unavailable" + (lastStatus ? " (" + lastStatus + ")" : ""));
    },
  });

  app.post("/v1/media", { preHandler: authenticate }, async (req) => {
    const part = await req.file({ limits: { fileSize: config.maxUploadBytes } });
    if (!part) throw notFound("No file uploaded (expected multipart field 'file')");
    const uploaded = await storeUpload(part, req.auth!.sub);
    // Legacy Bot API mirror. The MTProto gateway path returns a Telegram-backed
    // row immediately, so this is a no-op there; keep it for local-only installs.
    void mirrorAttachmentToTelegram(uploaded.id).catch((err) => {
      req.log.warn({ err, attachmentId: uploaded.id }, "telegram media mirror failed");
    });
    return uploaded;
  });

  // Uploads carry megabytes; streaming them through a Cloudflare Worker burns
  // the free CPU budget. When the tunnel hostname is known locally, hand the
  // client a URL that reaches the gateway directly (still a signed ticket).
  let tunnelBase = "";
  let tunnelCheckedAt = 0;
  const tunnelFile = config.telegramGateway.tunnelFile;
  function currentTunnel(): string {
    if (!tunnelFile) return "";
    const now = Date.now();
    if (now - tunnelCheckedAt < 10_000) return tunnelBase;
    tunnelCheckedAt = now;
    try {
      tunnelBase = readFileSync(tunnelFile, "utf8").trim().replace(/\/$/, "");
    } catch {
      tunnelBase = "";
    }
    return /^https:\/\//i.test(tunnelBase) ? tunnelBase : (tunnelBase = "");
  }

  app.post("/v1/media/upload-token", { preHandler: authenticate }, async (req) => {
    const publicBase = config.telegramGateway.fallbackUrl.replace(/\/$/, "");
    const uploadBase = currentTunnel()
      ? currentTunnel() + "/internal/upload"
      : config.telegramGateway.uploadUrl.replace(/\/$/, "");
    if ((!publicBase && !uploadBase) || (!/^https?:\/\//i.test(publicBase) && !/^https?:\/\//i.test(uploadBase))) {
      return { url: "" };
    }
    const expires = Math.floor(Date.now() / 1000) + 10 * 60;
    const payload = JSON.stringify(["upload", req.auth!.sub, expires]);
    const secret = config.mediaPublic.signingSecret || config.jwtSecret;
    if (!secret) return { url: "" };
    const signature = createHmac("sha256", secret).update(payload).digest("base64url");
    const url = new URL(uploadBase ? uploadBase : publicBase + "/internal/upload");
    url.searchParams.set("u", req.auth!.sub);
    url.searchParams.set("e", String(expires));
    url.searchParams.set("s", signature);
    return { id: randomUUID(), url: url.toString() };
  });

  app.post("/v1/media/complete", { preHandler: authenticate }, async (req) => {
    const input = z.object({
      id: z.string().uuid(),
      botId: z.number().int().positive(),
      messageId: z.number().int().positive(),
      filename: z.string().min(1).max(300),
      mime: z.string().min(1).max(160),
      bytes: z.number().int().positive(),
      width: z.number().int().positive().nullable().optional(),
      height: z.number().int().positive().nullable().optional(),
      durationMs: z.number().int().nonnegative().nullable().optional(),
    }).parse(req.body);
    const fromMime = input.mime.startsWith("image/") ? "image"
      : input.mime.startsWith("video/") ? "video"
      : input.mime.startsWith("audio/") ? "audio" : null;
    const kind = fromMime ?? (/[.](m4a|mp3|ogg|oga|opus|wav|aac|flac|amr|weba|caf)$/i.test(input.filename) ? "audio"
      : /[.](mp4|m4v|mov|webm|mkv|3gp)$/i.test(input.filename) ? "video"
      : /[.](png|jpe?g|gif|webp|heic|heif|avif)$/i.test(input.filename) ? "image" : "file");
    const filename = input.filename.replace(/[\/\\]/g, "_").slice(0, 300) || "file";
    const storageKey = "tg:" + input.botId + ":" + input.messageId;
    const row = await one<{ id: string }>(
      "insert into attachments (id, uploader_id, kind, filename, mime, bytes, width, height, duration_ms, storage, storage_key) " +
        "values ($1,$2,$3,$4,$5,$6,$7,$8,$9,'telegram',$10) " +
        "on conflict (id) do update set uploader_id = excluded.uploader_id, width = excluded.width, height = excluded.height, duration_ms = excluded.duration_ms where attachments.uploader_id = excluded.uploader_id returning id",
      [input.id, req.auth!.sub, kind, filename, input.mime, input.bytes, input.width ?? null, input.height ?? null, input.durationMs ?? null, storageKey],
    );
    if (!row) throw new Error("failed to record attachment");
    return {
      id: row.id,
      kind,
      filename,
      mime: input.mime,
      bytes: input.bytes,
      width: input.width ?? null,
      height: input.height ?? null,
      durationMs: input.durationMs ?? null,
      url: "/v1/media/" + row.id,
      sha256: null,
    };
  });

  app.get("/v1/media/:id", { preHandler: authenticate }, async (req, reply: FastifyReply) => {
    const { id } = z.object({ id: z.string() }).parse(req.params);
    // Single query: fetch attachment + message conversation + membership.
    // Saves 2 round trips vs the sequential attachment->message->member lookups.
    const row = await one<
      DownloadAttachment & { conversation_id: string | null; is_member: string | null }
    >(
      "select a.id, a.message_id, a.uploader_id, a.kind, a.storage, a.storage_key, a.bytes, a.mime, a.filename, a.telegram_file_id, " +
        "m.conversation_id, cm.user_id as is_member " +
        "from attachments a " +
        "left join messages m on m.id = a.message_id " +
        "left join conversation_members cm on cm.conversation_id = m.conversation_id and cm.user_id = $2 " +
        "where a.id = $1",
      [id, req.auth!.sub],
    );
    if (!row) throw notFound("Attachment not found");

    if (row.message_id) {
      if (!row.conversation_id) throw notFound("Attachment not found");
      if (!row.is_member) throw forbidden("You cannot access this file");
    } else if (row.uploader_id !== req.auth!.sub) {
      throw forbidden("You cannot access this file");
    }

    const attachment: DownloadAttachment = {
      id: row.id,
      message_id: row.message_id,
      uploader_id: row.uploader_id,
      kind: row.kind,
      storage: row.storage,
      storage_key: row.storage_key,
      bytes: row.bytes,
      mime: row.mime,
      filename: row.filename,
      telegram_file_id: row.telegram_file_id,
    };
    return deliverAttachment(reply, attachment, req.log);
  });
}
