import { createHash } from "node:crypto";
import type { FastifyInstance } from "fastify";
import { z } from "zod";
import type { Cache } from "../cache.js";
import { config } from "../config.js";
import { badRequest, parse } from "../errors.js";
import { makeAuthenticate } from "../http/auth.js";

/**
 * Social links are resolved by a self-hosted cobalt instance. The phones only
 * receive a playable URL behind the media worker, never the instance itself.
 */
const EMBED_HOSTS = [
  "youtube.com",
  "youtu.be",
  "m.youtube.com",
  "music.youtube.com",
  "tiktok.com",
  "vm.tiktok.com",
  "vt.tiktok.com",
  "instagram.com",
  "twitter.com",
  "x.com",
  "reddit.com",
  "redd.it",
  "facebook.com",
  "fb.watch",
  "vimeo.com",
  "dailymotion.com",
  "dai.ly",
  "twitch.tv",
  "clips.twitch.tv",
  "soundcloud.com",
  "pinterest.com",
  "bilibili.com",
  "snapchat.com",
  "tumblr.com",
  "ok.ru",
  "rutube.ru",
  "streamable.com",
  "loom.com",
  "bsky.app",
];

// Cobalt tunnel links are single-use and expire quickly, so resolved media is
// never cached. Only "nothing to preview" answers are remembered.
const NEGATIVE_TTL_SECONDS = 5 * 60;

function supported(host: string): boolean {
  const clean = host.toLowerCase().replace(/^www\./, "");
  return EMBED_HOSTS.some((entry) => clean === entry || clean.endsWith("." + entry));
}

function rewrite(url: string): string {
  const base = config.cobalt.publicBase.replace(/\/$/, "");
  return url
    .replace(/^https?:\/\/(127\.0\.0\.1|localhost|\[::1\]):9000/, base)
    .replace(/^https?:\/\/(127\.0\.0\.1|localhost|\[::1\]):8789\/cobalt/, base);
}

type Cobalt = {
  status?: string;
  url?: string;
  filename?: string;
  error?: { code?: string };
  picker?: Array<{ type?: string; url?: string; thumb?: string }>;
};

export function registerEmbedRoutes(app: FastifyInstance, deps: { cache: Cache }): void {
  const authenticate = makeAuthenticate({ cache: deps.cache });

  app.post("/v1/embed/resolve", { preHandler: authenticate }, async (req) => {
    const input = parse(z.object({ url: z.string().url().max(2000) }), req.body);
    let host = "";
    try {
      host = new URL(input.url).hostname;
    } catch {
      throw badRequest("That link could not be read");
    }
    if (!supported(host)) return { status: "unsupported" as const };

    const key = "embed:v2:" + createHash("sha256").update(input.url).digest("hex");
    const cached = await deps.cache.get<Record<string, unknown>>(key).catch(() => null);
    if (cached) return cached;

    const body = JSON.stringify({
      url: input.url,
      videoQuality: "720",
      youtubeVideoCodec: "h264",
      youtubeDubLang: "en",
      disableMetadata: true,
    });
    let payload: Cobalt;
    try {
      const response = await fetch(config.cobalt.url, {
        method: "POST",
        headers: {
          accept: "application/json",
          "content-type": "application/json",
          "x-veil-origin-secret": config.telegramGateway.secret,
        },
        body,
        signal: AbortSignal.timeout(45_000),
      });
      if (!response.ok) return { status: "error" as const, code: "http_" + response.status };
      payload = (await response.json()) as Cobalt;
    } catch {
      return { status: "error" as const, code: "unreachable" };
    }

    if (payload.status === "tunnel" || payload.status === "redirect") {
      if (!payload.url) return { status: "error" as const, code: "empty" };
      const result = {
        status: "ok" as const,
        kind: "video" as const,
        url: rewrite(payload.url),
        filename: payload.filename ?? null,
      };
      return result;
    }
    if (payload.status === "picker" && payload.picker?.length) {
      const items = payload.picker
        .filter((item) => item.url)
        .slice(0, 8)
        .map((item) => ({
          kind: item.type === "photo" ? "image" : "video",
          url: rewrite(item.url!),
          thumb: item.thumb ? rewrite(item.thumb) : null,
        }));
      return { status: "picker" as const, items };
    }
    const failure = {
      status: "error" as const,
      code: payload.error?.code ?? payload.status ?? "unknown",
    };
    await deps.cache.set(key, failure, NEGATIVE_TTL_SECONDS).catch(() => undefined);
    return failure;
  });
}
