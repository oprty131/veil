import type { FastifyInstance } from "fastify";
import { z } from "zod";
import { LoginInput, RefreshInput, RegisterInput } from "@veil/protocol";
import { config } from "../config.js";
import type { Cache } from "../cache.js";
import {
  loginUser,
  publicUserById,
  refreshSession,
  registerUser,
  revokeSession,
} from "../auth/service.js";
import { badRequest, notFound, parse } from "../errors.js";
import { clientIp, makeAuthenticate, rateLimit } from "../http/auth.js";
import { one, q } from "../db/index.js";
import { searchUsers } from "../services/conversations.js";
import { attachmentForDownload, storeUpload } from "../services/media.js";
import { deliverAttachment } from "../services/mediaDelivery.js";

const ProfileInput = z.object({
  displayName: z.string().min(1).max(60).optional(),
  avatarUrl: z.string().url().max(500).nullable().optional(),
});

export function registerAuthRoutes(app: FastifyInstance, deps: { cache: Cache }): void {
  const authenticate = makeAuthenticate({ cache: deps.cache });

  app.post("/v1/auth/register", async (req) => {
    await rateLimit(deps.cache, "register:" + clientIp(req), 12, 60);
    const input = parse(RegisterInput, req.body);
    return registerUser(input, clientIp(req), req.headers["user-agent"] ?? "");
  });

  app.post("/v1/auth/login", async (req) => {
    await rateLimit(deps.cache, "login:" + clientIp(req), 20, 60);
    const input = parse(LoginInput, req.body);
    return loginUser(input, clientIp(req), req.headers["user-agent"] ?? "");
  });

  app.post("/v1/auth/refresh", async (req) => {
    const input = parse(RefreshInput, req.body);
    return refreshSession(input.refreshToken, input.deviceId);
  });

  app.post("/v1/auth/logout", { preHandler: authenticate }, async (req) => {
    const auth = req.auth!;
    await revokeSession(auth.sid);
    await deps.cache
      .set("revoked-session:" + auth.sid, true, config.accessTokenTtlSec + 60)
      .catch(() => undefined);
    return { ok: true };
  });

  app.get("/v1/users/me", { preHandler: authenticate }, async (req) => {
    const user = await publicUserById(req.auth!.sub);
    if (!user) throw notFound("User not found");
    return user;
  });

  app.patch("/v1/users/me", { preHandler: authenticate }, async (req) => {
    const input = parse(ProfileInput, req.body);
    const rows = input.avatarUrl === undefined
      ? await q<{ id: string }>(
          "update users set display_name = coalesce($1, display_name), updated_at = now() where id = $2 returning id",
          [input.displayName ?? null, req.auth!.sub],
        )
      : await q<{ id: string }>(
          "update users set display_name = coalesce($1, display_name), avatar_url = $2, updated_at = now() where id = $3 returning id",
          [input.displayName ?? null, input.avatarUrl, req.auth!.sub],
        );
    if (!rows.length) throw notFound("User not found");
    return publicUserById(req.auth!.sub);
  });

  app.post("/v1/users/me/avatar", { preHandler: authenticate }, async (req) => {
    const part = await req.file({ limits: { fileSize: config.avatarMaxBytes } });
    if (!part) throw badRequest("No image uploaded (expected multipart field 'file')");
    if (!part.mimetype.toLowerCase().startsWith("image/")) throw badRequest("Avatar must be an image");
    const uploaded = await storeUpload(part, req.auth!.sub);
    await q("update users set avatar_url = $1, updated_at = now() where id = $2", [
      "/v1/media/" + uploaded.id,
      req.auth!.sub,
    ]);
    const user = await publicUserById(req.auth!.sub);
    if (!user) throw notFound("User not found");
    return user;
  });

  app.delete("/v1/users/me/avatar", { preHandler: authenticate }, async (req) => {
    await q("update users set avatar_url = null, updated_at = now() where id = $1", [req.auth!.sub]);
    return { ok: true };
  });

  // Public so avatars render in AsyncImage/Coil without leaking the bearer token
  // into image caches. Uploaded avatars are UUID attachment URLs and cannot be
  // enumerated; external avatar URLs are redirected through unchanged.
  app.get("/v1/avatars/:id", async (req, reply) => {
    const { id } = parse(z.object({ id: z.string().uuid() }), req.params);
    const row = await one<{ avatar_url: string | null }>("select avatar_url from users where id = $1", [id]);
    if (!row?.avatar_url) throw notFound("Avatar not found");
    const avatar = row.avatar_url;
    if (avatar.startsWith("http://") || avatar.startsWith("https://")) return reply.redirect(avatar);
    if (!avatar.startsWith("/v1/media/")) throw notFound("Avatar not found");
    const attachment = await attachmentForDownload(avatar.slice("/v1/media/".length));
    if (attachment.kind !== "image" || attachment.message_id !== null) throw notFound("Avatar not found");
    return deliverAttachment(reply, attachment, req.log, "public, max-age=300");
  });

  app.get("/v1/users", { preHandler: authenticate }, async (req) => {
    const query = z.object({ q: z.string().max(60).default("") }).parse(req.query);
    return searchUsers(req.auth!.sub, query.q);
  });

  app.get("/v1/users/:id", { preHandler: authenticate }, async (req) => {
    const params = z.object({ id: z.string() }).parse(req.params);
    const user = await publicUserById(params.id);
    if (!user) throw notFound("User not found");
    return user;
  });

  app.get("/v1/devices", { preHandler: authenticate }, async (req) => {
    return q(
      "select id, name, platform, last_seen_at as \"lastSeenAt\", created_at as \"createdAt\" from devices where user_id = $1 and revoked_at is null order by last_seen_at desc",
      [req.auth!.sub],
    );
  });

  app.delete("/v1/devices/:id", { preHandler: authenticate }, async (req) => {
    const params = z.object({ id: z.string().uuid() }).parse(req.params);
    await q("update devices set revoked_at = now() where id = $1 and user_id = $2", [params.id, req.auth!.sub]);
    await q("update sessions set revoked_at = now() where device_id = $1", [params.id]);
    return { ok: true };
  });

  app.get("/v1/config", async () => ({
    livekit: Boolean(config.livekit.url),
    livekitUrl: config.livekit.url || null,
    archiveAfterDays: config.archive.afterDays,
    telegramArchive: Boolean(config.telegram.botToken && config.telegram.chatId),
    maxUploadBytes: config.maxUploadBytes,
    ice: config.ice,
  }));
}
