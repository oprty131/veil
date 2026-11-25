import type { FastifyReply, FastifyRequest } from "fastify";
import { verifyAccessToken } from "../auth/tokens.js";
import type { Cache } from "../cache.js";
import { tooMany, unauthorized } from "../errors.js";

export type AuthDeps = { cache: Cache };

export function makeAuthenticate(deps: AuthDeps) {
  return async function authenticate(req: FastifyRequest, _reply: FastifyReply): Promise<void> {
    const header = req.headers.authorization;
    if (!header?.startsWith("Bearer ")) throw unauthorized();
    const claims = await verifyAccessToken(header.slice(7));
    const revoked = await deps.cache.get<boolean>("revoked-session:" + claims.sid).catch(() => null);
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
