import type { FastifyInstance, FastifyReply } from "fastify";
import { z } from "zod";
import type { Cache } from "../cache.js";
import { one } from "../db/index.js";
import { forbidden, notFound } from "../errors.js";
import { makeAuthenticate } from "../http/auth.js";
import { attachmentForDownload, mirrorAttachmentToTelegram, storeUpload } from "../services/media.js";
import { deliverAttachment } from "../services/mediaDelivery.js";

export function registerMediaRoutes(app: FastifyInstance, deps: { cache: Cache }): void {
  const authenticate = makeAuthenticate({ cache: deps.cache });

  app.post("/v1/media", { preHandler: authenticate }, async (req) => {
    const part = await req.file({ limits: { fileSize: 1024 * 1024 * 1024 } });
    if (!part) throw notFound("No file uploaded (expected multipart field 'file')");
    const uploaded = await storeUpload(part, req.auth!.sub);
    // Mirror in the background: a slow or unavailable Telegram must not delay
    // the upload response. The local file remains the source of truth, and the
    // archive worker will retry old attachments later if this attempt fails.
    void mirrorAttachmentToTelegram(uploaded.id).catch((err) => {
      req.log.warn({ err, attachmentId: uploaded.id }, "telegram media mirror failed");
    });
    return uploaded;
  });

  app.get("/v1/media/:id", { preHandler: authenticate }, async (req, reply: FastifyReply) => {
    const { id } = z.object({ id: z.string() }).parse(req.params);
    const attachment = await attachmentForDownload(id);
    if (attachment.message_id) {
      const message = await one<{ conversation_id: string }>("select conversation_id from messages where id = $1", [
        attachment.message_id,
      ]);
      if (!message) throw notFound("Attachment not found");
      const member = await one<{ user_id: string }>(
        "select user_id from conversation_members where conversation_id = $1 and user_id = $2",
        [message.conversation_id, req.auth!.sub],
      );
      if (!member) throw forbidden("You cannot access this file");
    } else if (attachment.uploader_id !== req.auth!.sub) {
      throw forbidden("You cannot access this file");
    }

    return deliverAttachment(reply, attachment, req.log);
  });
}
