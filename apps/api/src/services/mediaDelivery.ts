import type { FastifyBaseLogger, FastifyReply } from "fastify";
import { createReadStream } from "node:fs";
import { writeFile } from "node:fs/promises";
import { notFound } from "../errors.js";
import { b2Get } from "../storage/b2.js";
import { attachmentPath, cacheTelegramMedia, storagePath, type DownloadAttachment } from "./media.js";
import { signedMediaUrl } from "./signedMedia.js";
import { downloadFile } from "./telegram.js";

/** Stream an attachment from local disk, B2, or the legacy Telegram archive. */
export async function deliverAttachment(
  reply: FastifyReply,
  attachment: DownloadAttachment,
  log: FastifyBaseLogger,
  cacheControl = "private, max-age=86400",
): Promise<FastifyReply> {
  if (attachment.storage === "telegram" && attachment.storage_key) {
    const signed = signedMediaUrl({
      id: attachment.id,
      storageKey: attachment.storage_key,
      mime: attachment.mime,
      filename: attachment.filename,
      kind: attachment.kind,
      bytes: Number(attachment.bytes),
    });
    if (signed.startsWith("/v1/media/")) throw notFound("Media delivery is not configured");
    return reply.redirect(signed);
  }

  reply.header("cache-control", cacheControl);
  reply.header("content-disposition", "inline; filename=\"" + attachment.filename.replace(/"/g, "") + "\"");
  reply.type(attachment.mime);

  const local = await attachmentPath(attachment.storage_key);
  if (local) {
    // Do not set content-length here: Fastify sends streams chunked, and an
    // explicit header can make it close the stream with a zero-length body.
    return reply.send(createReadStream(local.path));
  }

  if (attachment.storage === "b2") {
    try {
      const object = await b2Get(attachment.storage_key);
      if (object.contentType) reply.type(object.contentType);
      // Images are small and hot (avatars, message photos). Read them once,
      // retain a local copy, and serve future requests from disk instead of
      // spending a B2 Class B transaction per render.
      if (attachment.kind === "image" && Number(attachment.bytes) <= 20 * 1024 * 1024) {
        const buffer = Buffer.from(await new Response(object.body).arrayBuffer());
        await writeFile(storagePath(attachment.storage_key), buffer).catch(() => undefined);
        reply.header("content-length", String(buffer.length));
        return reply.send(buffer);
      }
      return reply.send(object.body);
    } catch (err) {
      log.error({ err, attachmentId: attachment.id }, "B2 media fetch failed");
      throw notFound("File storage is temporarily unavailable");
    }
  }

  if (attachment.telegram_file_id) {
    try {
      const buffer = await downloadFile(attachment.telegram_file_id);
      await cacheTelegramMedia(attachment.storage_key, buffer).catch((err) => {
        log.warn({ err }, "telegram media cache write failed");
      });
      reply.header("content-length", String(buffer.length));
      return reply.send(buffer);
    } catch (err) {
      log.error({ err }, "telegram media fetch failed");
      throw notFound("File archive is temporarily unavailable");
    }
  }

  throw notFound("File payload not found");
}
