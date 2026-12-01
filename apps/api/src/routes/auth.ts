import type { FastifyInstance } from "fastify";
import { z } from "zod";
import { LoginInput, RefreshInput, RegisterInput } from "@veil/protocol";
import { config } from "../config.js";
import type { Cache } from "../cache.js";
import type { Hub } from "../realtime/hub.js";
import {
  loginUser,
  publicUserById,
  refreshSession,
  registerUser,
  revokeSession,
} from "../auth/service.js";
import { badRequest, conflict, notFound, parse } from "../errors.js";
import { hashPassword, verifyPassword } from "../auth/password.js";
import { clearRevocationCache, clientIp, makeAuthenticate, rateLimit } from "../http/auth.js";
import { one, q } from "../db/index.js";
import { searchUsers } from "../services/conversations.js";
import { attachmentForDownload, storeUpload } from "../services/media.js";
import { deliverAttachment } from "../services/mediaDelivery.js";
import { signedMediaUrl } from "../services/signedMedia.js";

const ProfileInput = z.object({
  displayName: z.string().min(1).max(60).optional(),
  username: z.string().min(3).max(32).regex(/^[A-Za-z0-9_]+$/).optional(),
  avatarUrl: z.string().url().max(500).nullable().optional(),
});

export function registerAuthRoutes(app: FastifyInstance, deps: { cache: Cache; hub: Hub }): void {
  const authenticate = makeAuthenticate({ cache: deps.cache });

  async function notifyProfile(user: Awaited<ReturnType<typeof publicUserById>>): Promise<void> {
    if (!user) return;
    const peers = await q<{ user_id: string }>(
      "select distinct m2.user_id from conversation_members m1 " +
        "join conversation_members m2 on m2.conversation_id = m1.conversation_id " +
        "where m1.user_id = $1 and m2.user_id <> $1",
      [user.id],
    ).catch(() => []);
    await deps.hub.deliver([user.id, ...peers.map((p) => p.user_id)], { t: "profile.updated", user });
  }

  app.post("/v1/auth/register", async (req) => {
    // Mobile carriers put many users behind one NAT address, so the per-IP
    // budget has to be generous; account-level abuse is limited separately.
    await rateLimit(deps.cache, "register:" + clientIp(req), 40, 60);
    const input = parse(RegisterInput, req.body);
    return registerUser(input, clientIp(req), req.headers["user-agent"] ?? "");
  });

  app.post("/v1/auth/login", async (req) => {
    await rateLimit(deps.cache, "login:" + clientIp(req), 60, 60);
    const input = parse(LoginInput, req.body);
    // Brute force protection follows the account, not the shared IP.
    await rateLimit(deps.cache, "login-user:" + input.username.trim().toLowerCase(), 10, 60);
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
    clearRevocationCache(auth.sid);
    return { ok: true };
  });

  app.get("/v1/users/me", { preHandler: authenticate }, async (req) => {
    const user = await publicUserById(req.auth!.sub);
    if (!user) throw notFound("User not found");
    return user;
  });

  app.patch("/v1/users/me", { preHandler: authenticate }, async (req) => {
    const input = parse(ProfileInput, req.body);
    const current = await one<{ handle: string; username_changed_at: Date | null }>(
      "select handle, username_changed_at from users where id = $1",
      [req.auth!.sub],
    );
    if (!current) throw notFound("User not found");
    let nextHandle: string | null = null;
    if (input.username && input.username.toLowerCase() !== current.handle) {
      const last = current.username_changed_at ? new Date(current.username_changed_at).getTime() : 0;
      const week = 7 * 24 * 60 * 60 * 1000;
      if (last && Date.now() - last < week) {
        const days = Math.ceil((week - (Date.now() - last)) / (24 * 60 * 60 * 1000));
        throw badRequest(`You can change your username again in ${days} day${days === 1 ? "" : "s"}`);
      }
      const taken = await one<{ id: string }>(
        "select id from users where lower(handle) = lower($1) and id <> $2",
        [input.username, req.auth!.sub],
      );
      if (taken) throw conflict("Username already taken");
      nextHandle = input.username.toLowerCase();
    }
    const rows = await q<{ id: string }>(
      "update users set display_name = coalesce($1, display_name), handle = coalesce($2, handle), " +
        "avatar_url = case when $3 then $4 else avatar_url end, " +
        "username_changed_at = case when $2 is null then username_changed_at else now() end, " +
        "updated_at = now() where id = $5 returning id",
      [input.displayName ?? null, nextHandle, input.avatarUrl !== undefined, input.avatarUrl ?? null, req.auth!.sub],
    );
    if (!rows.length) throw notFound("User not found");
    const user = await publicUserById(req.auth!.sub);
    await notifyProfile(user);
    return user;
  });

  app.post("/v1/users/me/password", { preHandler: authenticate }, async (req) => {
    const input = parse(
      z.object({
        oldPassword: z.string().min(8).max(200),
        newPassword: z.string().min(8).max(200),
      }),
      req.body,
    );
    const row = await one<{ password_hash: string }>(
      "select password_hash from users where id = $1",
      [req.auth!.sub],
    );
    if (!row) throw notFound("User not found");
    if (!(await verifyPassword(input.oldPassword, row.password_hash))) {
      throw badRequest("Current password is incorrect");
    }
    await q("update users set password_hash = $1, updated_at = now() where id = $2", [
      await hashPassword(input.newPassword),
      req.auth!.sub,
    ]);
    // Sign out the other devices; keep the session that made the change.
    await q(
      "update sessions set revoked_at = now() where user_id = $1 and id <> $2 and revoked_at is null",
      [req.auth!.sub, req.auth!.sid],
    );
    await clearRevocationCache();
    return { ok: true };
  });

  app.post("/v1/users/me/avatar", { preHandler: authenticate }, async (req) => {
    const part = await req.file({ limits: { fileSize: config.avatarMaxBytes } });
    if (!part) throw badRequest("No image uploaded (expected multipart field 'file')");
    if (!part.mimetype.toLowerCase().startsWith("image/")) throw badRequest("Avatar must be an image");
    // Keep a local copy only while the signed B2/Cloudflare path is disabled.
    // Once enabled, avatars are B2-only like chat media.
    const workerEnabled = Boolean(config.mediaPublic.base);
    const uploaded = await storeUpload(part, req.auth!.sub, { keepLocal: !workerEnabled });
    // Store the attachment reference, not a signed URL. The public avatar
    // route signs it per request and keeps the client's cache key stable.
    const avatarUrl = "/v1/media/" + uploaded.id;
    await q("update users set avatar_url = $1, updated_at = now() where id = $2", [
      avatarUrl,
      req.auth!.sub,
    ]);
    const user = await publicUserById(req.auth!.sub);
    if (!user) throw notFound("User not found");
    await notifyProfile(user);
    return user;
  });

  app.delete("/v1/users/me/avatar", { preHandler: authenticate }, async (req) => {
    await q("update users set avatar_url = null, updated_at = now() where id = $1", [req.auth!.sub]);
    await notifyProfile(await publicUserById(req.auth!.sub));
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
    let attachmentId: string | null = null;
    if (avatar.startsWith("/v1/media/")) {
      attachmentId = avatar.slice("/v1/media/".length).split(/[?#]/)[0] ?? null;
    } else if (avatar.startsWith("/m/")) {
      attachmentId = avatar.slice(3).split(/[?#/]/)[0] ?? null;
    } else if (avatar.startsWith("http://") || avatar.startsWith("https://")) {
      // Legacy rows stored the signed media URL. Serve our own media directly
      // (one round trip instead of redirect + fetch); other hosts are external
      // avatars and still redirect unchanged.
      try {
        const url = new URL(avatar);
        if (url.pathname.startsWith("/m/")) {
          attachmentId = url.pathname.slice(3).split("/")[0] ?? null;
        } else if (url.pathname.startsWith("/v1/media/")) {
          attachmentId = url.pathname.slice("/v1/media/".length).split("/")[0] ?? null;
        }
      } catch { /* fall through */ }
      if (!attachmentId) return reply.redirect(avatar);
    }
    if (!attachmentId) throw notFound("Avatar not found");
    const attachment = await attachmentForDownload(attachmentId);
    if (attachment.kind !== "image" || attachment.message_id !== null) throw notFound("Avatar not found");
    // Telegram-backed avatars are usually delivered with a redirect to the
    // signed media URL. Proxy the bytes here instead: the redirect target is
    // re-signed on every request, so the client could never reuse its cached
    // copy. One edge-cacheable response makes avatars instant after the first
    // paint and keeps a stable cache key.
    if (attachment.storage === "telegram" && attachment.storage_key) {
      const signed = signedMediaUrl({
        id: attachment.id,
        storageKey: attachment.storage_key,
        mime: attachment.mime,
        filename: attachment.filename,
        kind: attachment.kind,
        bytes: Number(attachment.bytes),
      });
      const upstream = await fetch(signed);
      if (!upstream.ok) throw notFound("Avatar not found");
      reply.header("cache-control", "public, max-age=3600");
      reply.type(attachment.mime || "image/jpeg");
      return reply.send(Buffer.from(await upstream.arrayBuffer()));
    }
    return deliverAttachment(reply, attachment, req.log, "public, max-age=3600");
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
    sfu: Boolean(config.sfu.url),
    archiveAfterDays: config.archive.afterDays,
    telegramArchive: Boolean(config.telegram.botToken && config.telegram.chatId),
    maxUploadBytes: config.maxUploadBytes,
    ice: { stunUrls: config.ice.stunUrls },
  }));
}
