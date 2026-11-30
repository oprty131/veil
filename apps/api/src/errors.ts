import type { FastifyReply, FastifyRequest } from "fastify";
import type { ZodType } from "zod";

export class AppError extends Error {
  constructor(
    readonly statusCode: number,
    readonly code: string,
    message: string,
    readonly details?: unknown,
  ) {
    super(message);
    this.name = "AppError";
  }
}

export const badRequest = (message: string, details?: unknown) => new AppError(400, "bad_request", message, details);
export const unauthorized = (message = "Not authenticated") => new AppError(401, "unauthorized", message);
export const forbidden = (message = "Not allowed") => new AppError(403, "forbidden", message);
export const notFound = (message = "Not found") => new AppError(404, "not_found", message);
export const conflict = (message: string) => new AppError(409, "conflict", message);
export const tooMany = (message = "Too many requests") => new AppError(429, "rate_limited", message);
export const unavailable = (message: string) => new AppError(503, "unavailable", message);

export function parse<T>(schema: ZodType<T>, data: unknown): T {
  const result = schema.safeParse(data);
  if (!result.success) {
    throw badRequest("Invalid request", result.error.issues.map((i) => ({ path: i.path.join("."), message: i.message })));
  }
  return result.data;
}

export async function errorHandler(err: unknown, _req: FastifyRequest, reply: FastifyReply): Promise<void> {
  if (err instanceof AppError) {
    _req.log.warn(
      { status: err.statusCode, code: err.code, message: err.message, method: _req.method, url: _req.url },
      "request rejected",
    );
    await reply.status(err.statusCode).send({
      error: { code: err.code, message: err.message, details: err.details },
    });
    return;
  }
  const anyErr = err as { statusCode?: number; code?: string; message?: string };
  if (anyErr.statusCode && anyErr.statusCode < 500) {
    _req.log.warn(
      { status: anyErr.statusCode, code: anyErr.code, message: anyErr.message, method: _req.method, url: _req.url },
      "request rejected",
    );
    await reply.status(anyErr.statusCode).send({
      error: { code: anyErr.code ?? "bad_request", message: anyErr.message ?? "Bad request" },
    });
    return;
  }
  console.error("[api] unhandled error", err);
  await reply.status(500).send({ error: { code: "internal", message: "Internal server error" } });
}
