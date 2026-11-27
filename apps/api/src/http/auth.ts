import type { FastifyReply, FastifyRequest } from "fastify";
import { verifyAccessToken } from "../auth/tokens.js";
import type { Cache } from "../cache.js";
import { tooMany, unauthorized } from "../errors.js";

export type AuthDeps = { cache: Cache };

// Valkey is remote in this deployment. Checking a session's revocation on every
// request added a full round trip (~200 ms) to every authenticated call. Cache
// the negative answer briefly; a revoked session is still rejected everywhere
// within this window, and the window is short enough for normal use.
const REVOCATION_TTL_MS = 10_000;
const revocationCache = new Map<string, { revoked: boolean; expires: number }>();

export function clearRevocationCache(sessionId?: string): void {
  if (sessionId) revocationCache.delete(sessionId);
  else revocationCache.clear();
}

export function makeAuthenticate(deps: AuthDeps) {
  return async function authenticate(req: FastifyRequest, _reply: FastifyReply): Promise<void> {
    const header = req.headers.authorization;
    if (!header?.startsWith("Bearer ")) throw unauthorized();
    const claims = await verifyAccessToken(header.slice(7));
    const cacheKey = "revoked-session:" + claims.sid;
    const cached = revocationCache.get(claims.sid);
    let revoked: boolean | null;
    if (cached && cached.expires > Date.now()) {
      revoked = cached.revoked;
    } else {
      revoked = await deps.cache.get<boolean>(cacheKey).catch(() => null);
      if (revocationCache.size > 5000) {
        const now = Date.now();
        for (const [id, entry] of revocationCache) if (entry.expires <= now) revocationCache.delete(id);
      }
      revocationCache.set(claims.sid, {
        revoked: revoked === true,
        expires: Date.now() + (revoked === true ? 60_000 : REVOCATION_TTL_MS),
      });
    }
    if (revoked) throw unauthorized("Session has been revoked");
    req.auth = claims;
  };
}

export async function rateLimit(cache: Cache, key: string, limit: number, windowSec: number): Promise<void> {
  const count = await cache.incr("rl:" + key, windowSec).catch(() => 0);
  if (count > limit) throw tooMany("Too many requests, slow down");
}

export function clientIp(req: FastifyRequest): string {
  const fwd = req.headers["x-forwarded-for"];
  if (typeof fwd === "string" && fwd.length) return fwd.split(",")[0]!.trim();
  return req.ip;
}
