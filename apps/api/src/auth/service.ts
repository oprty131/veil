import { createHash, randomBytes } from "node:crypto";
import type { AuthTokens, LoginInput, RegisterInput } from "@veil/protocol";
import { one, q, tx } from "../db/index.js";
import { conflict, unauthorized } from "../errors.js";
import { hashPassword, verifyPassword } from "./password.js";
import { signAccessToken } from "./tokens.js";
import { config } from "../config.js";

type UserRow = {
  id: string;
  username: string;
  display_name: string;
  avatar_url: string | null;
  last_seen_at: string | null;
  password_hash: string;
};

export type PublicUser = {
  id: string;
  username: string;
  displayName: string;
  avatarUrl: string | null;
  lastSeenAt: string | null;
};

export function toPublicUser(row: {
  id: string;
  username: string;
  display_name: string;
  avatar_url: string | null;
  last_seen_at: string | Date | null;
}): PublicUser {
  return {
    id: row.id,
    username: row.username,
    displayName: row.display_name,
    avatarUrl: publicAvatarUrl(row.id, row.avatar_url),
    lastSeenAt: row.last_seen_at instanceof Date ? row.last_seen_at.toISOString() : row.last_seen_at,
  };
}

/**
 * Uploaded avatars are stored as an attachment URL. Native clients cannot send
 * a bearer token in AsyncImage/Coil, so expose a stable public avatar endpoint
 * and make every avatar URL absolute for the mobile and desktop shells.
 *
 * The URL is deliberately stable (`/v1/avatars/<user>?v=<attachment>`), not a
 * time-limited signed media URL: signed URLs change every day, which defeats
 * the client image caches and made avatars reappear a second after launch.
 */
export function publicAvatarUrl(userId: string, raw: string | null): string | null {
  if (!raw) return null;
  const base = config.publicUrl.replace(/\/$/, "");
  let attachmentId: string | null = null;
  if (raw.startsWith("/v1/media/")) {
    attachmentId = raw.slice("/v1/media/".length).split(/[?#]/)[0] ?? null;
  } else if (raw.startsWith("/m/")) {
    attachmentId = raw.slice(3).split(/[?#/]/)[0] ?? null;
  } else if (raw.startsWith("http://") || raw.startsWith("https://")) {
    // Legacy rows (and clients from before this change) stored the signed
    // media URL itself. Map our own media URLs back to the stable route.
    try {
      const url = new URL(raw);
      const own = new Set([new URL(base).host]);
      if (config.mediaPublic.base) {
        try { own.add(new URL(config.mediaPublic.base).host); } catch { /* ignore */ }
      }
      if (own.has(url.host)) {
        if (url.pathname.startsWith("/m/")) {
          attachmentId = url.pathname.slice(3).split("/")[0] ?? null;
        } else if (url.pathname.startsWith("/v1/media/")) {
          attachmentId = url.pathname.slice("/v1/media/".length).split("/")[0] ?? null;
        }
      } else {
        return raw;
      }
    } catch {
      return raw;
    }
  }
  if (attachmentId) {
    // The `v` query is a cache-buster: a new upload is visible immediately in
    // AsyncImage/Coil/WPF caches, while the route itself stays stable.
    return base + "/v1/avatars/" + userId + "?v=" + encodeURIComponent(attachmentId);
  }
  if (raw.startsWith("/")) return base + raw;
  return raw;
}

function sha256(value: string): string {
  return createHash("sha256").update(value).digest("hex");
}

function newRefreshToken(): string {
  return randomBytes(32).toString("base64url");
}

export async function registerUser(input: RegisterInput, ip: string, ua: string): Promise<AuthTokens> {
  const handle = input.username.toLowerCase();
  const passwordHash = await hashPassword(input.password);

  return tx(async (t) => {
    const exists = await t.one<{ id: string }>("select id from users where handle = $1", [handle]);
    if (exists) throw conflict("Username already taken");
    const user = await t.one<UserRow>(
      "insert into users (username, handle, display_name, password_hash) " +
        "values ($1,$2,$3,$4) returning id, username, display_name, avatar_url, last_seen_at, password_hash",
      [input.username, handle, input.displayName, passwordHash],
    );
    if (!user) throw new Error("failed to create user");
    await t.exec(
      "insert into devices (id, user_id, name, platform) values ($1,$2,$3,$4) " +
        "on conflict (id) do update set name = excluded.name, platform = excluded.platform, revoked_at = null",
      [input.device.id, user.id, input.device.name, input.device.platform],
    );
    const refreshToken = newRefreshToken();
    const session = await t.one<{ id: string }>(
      "insert into sessions (user_id, device_id, refresh_hash, expires_at, ip, user_agent) " +
        "values ($1,$2,$3, now() + ($4 || ' seconds')::interval, $5, $6) returning id",
      [user.id, input.device.id, sha256(refreshToken), String(config.refreshTokenTtlSec), ip, ua.slice(0, 300)],
    );
    if (!session) throw new Error("failed to create session");
    const accessToken = await signAccessToken({ sub: user.id, did: input.device.id, sid: session.id });
    return {
      accessToken,
      refreshToken,
      accessExpiresIn: config.accessTokenTtlSec,
      user: toPublicUser(user),
      deviceId: input.device.id,
    };
  });
}

export async function loginUser(input: LoginInput, ip: string, ua: string): Promise<AuthTokens> {
  const handle = input.username.toLowerCase();
  const user = await one<UserRow>("select * from users where handle = $1", [handle]);
  const ok = user ? await verifyPassword(input.password, user.password_hash) : false;
  if (!user || !ok) throw unauthorized("Invalid username or password");

  await tx(async (t) => {
    await t.exec(
      "insert into devices (id, user_id, name, platform) values ($1,$2,$3,$4) " +
        "on conflict (id) do update set name = excluded.name, platform = excluded.platform, revoked_at = null, last_seen_at = now()",
      [input.device.id, user.id, input.device.name, input.device.platform],
    );
    await t.exec("update users set last_seen_at = now() where id = $1", [user.id]);
  });

  const refreshToken = newRefreshToken();
  const session = await one<{ id: string }>(
    "insert into sessions (user_id, device_id, refresh_hash, expires_at, ip, user_agent) " +
      "values ($1,$2,$3, now() + ($4 || ' seconds')::interval, $5, $6) returning id",
    [user.id, input.device.id, sha256(refreshToken), String(config.refreshTokenTtlSec), ip, ua.slice(0, 300)],
  );
  if (!session) throw new Error("failed to create session");
  const accessToken = await signAccessToken({ sub: user.id, did: input.device.id, sid: session.id });
  return {
    accessToken,
    refreshToken,
    accessExpiresIn: config.accessTokenTtlSec,
    user: toPublicUser(user),
    deviceId: input.device.id,
  };
}

export async function refreshSession(refreshToken: string, deviceId: string): Promise<AuthTokens> {
  const hash = sha256(refreshToken);
  const session = await one<{
    id: string;
    user_id: string;
    device_id: string;
    expires_at: string;
    revoked_at: string | null;
  }>("select id, user_id, device_id, expires_at, revoked_at from sessions where refresh_hash = $1", [hash]);
  if (!session || session.revoked_at || new Date(session.expires_at).getTime() < Date.now()) {
    throw unauthorized("Refresh token is invalid");
  }
  if (session.device_id !== deviceId) throw unauthorized("Refresh token does not match device");
  const user = await one<UserRow>("select * from users where id = $1", [session.user_id]);
  if (!user) throw unauthorized("User no longer exists");
  const device = await one<{ id: string; name: string; platform: string }>(
    "select id, name, platform from devices where id = $1 and revoked_at is null",
    [deviceId],
  );
  if (!device) throw unauthorized("Device is not registered");

  // The refresh token is deliberately not rotated. Rotation looks safer on
  // paper, but it signs people out whenever a refresh response is lost (app
  // killed mid-write, edge timeout, or two requests racing): the client keeps
  // the old token while the server only knows the new hash. That failure hit
  // every device at once whenever the API restarted, because clients that got
  // a 502 while refreshing threw their session away. A stable token plus
  // explicit revocation gives the same protection without the lockout.
  await q("update sessions set last_used_at = now() where id = $1", [session.id]);
  const accessToken = await signAccessToken({ sub: user.id, did: deviceId, sid: session.id });
  return {
    accessToken,
    refreshToken,
    accessExpiresIn: config.accessTokenTtlSec,
    user: toPublicUser(user),
    deviceId,
  };
}

export async function revokeSession(sessionId: string): Promise<void> {
  await q("update sessions set revoked_at = now() where id = $1", [sessionId]);
}

export async function revokeDevice(userId: string, deviceId: string): Promise<void> {
  await q("update devices set revoked_at = now() where id = $1 and user_id = $2", [deviceId, userId]);
  await q("update sessions set revoked_at = now() where device_id = $1 and user_id = $2", [deviceId, userId]);
}

export async function publicUserById(userId: string): Promise<PublicUser | null> {
  const row = await one<{
    id: string;
    username: string;
    display_name: string;
    avatar_url: string | null;
    last_seen_at: string | null;
  }>("select id, username, display_name, avatar_url, last_seen_at from users where id = $1", [userId]);
  return row ? toPublicUser(row) : null;
}
