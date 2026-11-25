import { SignJWT, jwtVerify } from "jose";
import { config } from "../config.js";
import { unauthorized } from "../errors.js";

const secret = new TextEncoder().encode(config.jwtSecret);

export type AccessClaims = {
  sub: string;
  did: string;
  sid: string;
};

export async function signAccessToken(claims: AccessClaims): Promise<string> {
  return new SignJWT({ did: claims.did, sid: claims.sid })
    .setProtectedHeader({ alg: "HS256", typ: "JWT" })
    .setSubject(claims.sub)
    .setIssuedAt()
    .setIssuer("veil")
    .setAudience("veil-app")
    .setExpirationTime(Math.floor(Date.now() / 1000) + config.accessTokenTtlSec)
    .sign(secret);
}

export async function verifyAccessToken(token: string): Promise<AccessClaims> {
  try {
    const { payload } = await jwtVerify(token, secret, { issuer: "veil", audience: "veil-app" });
    if (!payload.sub || typeof payload.did !== "string" || typeof payload.sid !== "string") {
      throw new Error("malformed claims");
    }
    return { sub: payload.sub, did: payload.did, sid: payload.sid };
  } catch {
    throw unauthorized("Invalid or expired token");
  }
}
