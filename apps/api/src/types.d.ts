import type { AccessClaims } from "./auth/tokens.js";

declare module "fastify" {
  interface FastifyRequest {
    auth?: AccessClaims;
  }
}
