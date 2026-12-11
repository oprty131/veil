import { existsSync, readFileSync } from "node:fs";
import { createHmac } from "node:crypto";
import path from "node:path";
import { parseEnv } from "node:util";

// Load .env without a dependency. Node >= 20.12 provides process.loadEnvFile.
// Look in the current directory and up to two parents (works for monorepo workspaces).
function findEnvFile(): string | null {
  let dir = process.cwd();
  for (let depth = 0; depth < 3; depth += 1) {
    const candidate = path.join(dir, ".env");
    if (existsSync(candidate)) return candidate;
    const parent = path.dirname(dir);
    if (parent === dir) break;
    dir = parent;
  }
  return null;
}

const envPath = findEnvFile();
if (envPath && typeof process.loadEnvFile === "function") {
  try {
    process.loadEnvFile(envPath);
    // process.loadEnvFile leaves inherited empty variables in place. An empty
    // value is almost always an unset shell variable, so fill it from .env
    // instead of silently disabling optional integrations (for example B2).
    const parsed = parseEnv(readFileSync(envPath, "utf8"));
    for (const [key, value] of Object.entries(parsed)) {
      if (process.env[key] === "") process.env[key] = value;
    }
  } catch {
    /* ignore malformed env file; non-empty explicit env wins */
  }
}

function str(name: string, fallback = ""): string {
  return process.env[name]?.trim() || fallback;
}

function int(name: string, fallback: number): number {
  const raw = process.env[name];
  if (!raw) return fallback;
  const n = Number.parseInt(raw, 10);
  return Number.isFinite(n) ? n : fallback;
}

function bool(name: string, fallback: boolean): boolean {
  const raw = process.env[name];
  if (raw === undefined) return fallback;
  return ["1", "true", "yes", "on"].includes(raw.toLowerCase());
}

function required(name: string): string {
  const v = str(name);
  if (!v) throw new Error("Missing required env var " + name);
  return v;
}

const mediaDir = path.resolve(str("MEDIA_DIR", "./data/media"));
// Release artifacts (APK/DMG/EXE) live on disk, not in the media spool or a
// database. Versioned URLs make them safe to cache at the edge.
const downloadsDir = path.resolve(str("DOWNLOADS_DIR", "./data/media"));

export const config = {
  env: str("NODE_ENV", "development"),
  port: int("PORT", 8080),
  host: str("HOST", "0.0.0.0"),
  publicUrl: str("PUBLIC_URL", "http://localhost:8080"),

  databaseUrl: required("DATABASE_URL"),
  pgSslRootCert: str("PGSSLROOTCERT", "./certs/veil-ca.pem"),

  jwtSecret: str("JWT_SECRET"),
  accessTokenTtlSec: int("ACCESS_TOKEN_TTL_SEC", 900),
  refreshTokenTtlSec: int("REFRESH_TOKEN_TTL_SEC", 60 * 60 * 24 * 60),

  valkeyUrl: str("VALKEY_URL"),
  valkeyTlsCa: str("VALKEY_TLS_CA"),
  valkeyPrefix: str("VALKEY_KEY_PREFIX", "veil"),

  mediaDir,
  downloadsDir,
  maxUploadBytes: int("MAX_UPLOAD_BYTES", 100 * 1024 * 1024),
  avatarMaxBytes: int("AVATAR_MAX_BYTES", 8 * 1024 * 1024),

  mediaPublic: {
    base: str("MEDIA_PUBLIC_BASE").replace(/\/$/, ""),
    streamBase: str("MEDIA_STREAM_BASE").replace(/\/$/, ""),
    signingSecret: str("MEDIA_SIGNING_SECRET"),
    urlTtlSec: int("MEDIA_URL_TTL_SEC", 24 * 60 * 60),
  },

  cobalt: {
    url: str("COBALT_URL", "http://127.0.0.1:8789/cobalt/"),
    publicBase: str("COBALT_PUBLIC_BASE", "https://media.peeky.cc/cobalt").replace(/\/$/, ""),
  },

  telegramGateway: {
    url: str("TELEGRAM_GATEWAY_URL").replace(/\/$/, ""),
    fallbackUrl: str("TELEGRAM_GATEWAY_FALLBACK_URL").replace(/\/$/, ""),
    uploadUrl: str("TELEGRAM_GATEWAY_UPLOAD_URL").replace(/\/$/, ""),
    tunnelFile: str("TELEGRAM_GATEWAY_TUNNEL_FILE"),
    secret: str("TELEGRAM_GATEWAY_SECRET"),
  },

  b2: {
    endpoint: str("B2_ENDPOINT", "https://s3.us-west-004.backblazeb2.com").replace(/\/$/, ""),
    region: str("B2_REGION", "us-west-004"),
    keyId: str("B2_KEY_ID"),
    applicationKey: str("B2_APPLICATION_KEY"),
    bucket: str("B2_BUCKET"),
    prefix: str("B2_PREFIX", "media"),
  },

  archive: {
    afterDays: int("ARCHIVE_AFTER_DAYS", 30),
    batchMessages: int("ARCHIVE_BATCH_MESSAGES", 200),
    batchBytes: int("ARCHIVE_BATCH_BYTES", 8_000_000),
    cronMs: int("ARCHIVE_CRON_MS", 60_000),
    archiveMedia: bool("ARCHIVE_MEDIA", true),
  },

  telegram: {
    botToken: str("TELEGRAM_BOT_TOKEN"),
    chatId: str("TELEGRAM_ARCHIVE_CHAT_ID"),
    apiBase: str("TELEGRAM_API_BASE", "https://api.telegram.org").replace(/\/$/, ""),
    // Mirror image/video/audio uploads into the channel as soon as they arrive.
    mediaOffload: bool("TELEGRAM_MEDIA_OFFLOAD", true),
    // Delete the local copy after a successful mirror. Telegram's Bot API caps downloads at 20 MB.
    mediaStore: bool("TELEGRAM_MEDIA_STORE", false),
  },

  p2p: {
    // 1:1 calls use direct WebRTC when both clients support it. The SFU stays
    // the fallback for group calls and for deployments that disable P2P.
    enabled: bool("P2P_CALLS", false),
  },

  sfu: {
    url: str("SFU_URL").replace(/\/$/, ""),
    sharedSecret: str("SFU_SHARED_SECRET"),
    callbackSecret: str("SFU_CALLBACK_SECRET"),
    publicUrl: str("SFU_PUBLIC_URL").replace(/\/$/, ""),
  },

  ice: {
    // Oracle coturn with time-limited HMAC credentials (coturn
    // use-auth-secret). Username is "<expiry>:veil".
    turnSecret: str("TURN_SECRET"),
    coturnUrl: str("COTURN_URL", "turn:turn.peeky.cc:3478?transport=udp"),
    turnTtlSec: int("TURN_TTL_SEC", 3600),
    meteredUrl: str("TURN_METERED_URL"),
    meteredUsername: str("TURN_METERED_USERNAME"),
    meteredCredential: str("TURN_METERED_CREDENTIAL"),
    stunUrls: str("STUN_URLS", "stun:stun.l.google.com:19302").split(",").map((s) => s.trim()).filter(Boolean),
    turnUrl: str("TURN_URL"),
    turnUsername: str("TURN_USERNAME"),
    turnCredential: str("TURN_CREDENTIAL"),
  },

  expoPushEnabled: bool("EXPO_PUSH_ENABLED", false),
} as const;

export function loadPgCa(): string | undefined {
  const p = path.resolve(process.cwd(), config.pgSslRootCert);
  if (!existsSync(p)) return undefined;
  return readFileSync(p, "utf8");
}

export function loadValkeyCa(): string | undefined {
  if (!config.valkeyTlsCa) return undefined;
  const p = path.resolve(process.cwd(), config.valkeyTlsCa);
  if (!existsSync(p)) return undefined;
  return readFileSync(p, "utf8");
}

export function assertProductionSecrets(): void {
  if (!config.jwtSecret || config.jwtSecret.length < 32) {
    throw new Error("JWT_SECRET must be at least 32 characters");
  }
}

export function sfuEnabled(): boolean {
  return Boolean(config.sfu.url && config.sfu.sharedSecret && config.sfu.callbackSecret);
}

export function b2Enabled(): boolean {
  return Boolean(
    config.b2.endpoint &&
      config.b2.region &&
      config.b2.keyId &&
      config.b2.applicationKey &&
      config.b2.bucket,
  );
}

export function telegramEnabled(): boolean {
  return Boolean(config.telegram.botToken && config.telegram.chatId);
}

export function telegramGatewayEnabled(): boolean {
  return Boolean(config.telegramGateway.url && config.telegramGateway.secret);
}

export function iceServers(): Array<Record<string, unknown>> {
  const servers: Array<Record<string, unknown>> = [];
  // Tier 1: free direct P2P through Cloudflare STUN (plus any configured STUN).
  const stun = ["stun:stun.cloudflare.com:3478", ...config.ice.stunUrls];
  if (stun.length) servers.push({ urls: Array.from(new Set(stun)) });

  // Tier 2: Metered open relay (free monthly allowance), when configured.
  if (config.ice.meteredUrl) {
    servers.push({
      urls: [config.ice.meteredUrl],
      username: config.ice.meteredUsername,
      credential: config.ice.meteredCredential,
    });
  }

  // Tier 3: self-hosted coturn with short-lived HMAC credentials.
  if (config.ice.turnSecret) {
    const expiry = Math.floor(Date.now() / 1000) + config.ice.turnTtlSec;
    const username = `${expiry}:veil`;
    const credential = createHmac("sha1", config.ice.turnSecret).update(username).digest("base64");
    servers.push({ urls: [config.ice.coturnUrl], username, credential });
  } else if (config.ice.turnUrl) {
    servers.push({
      urls: [config.ice.turnUrl],
      username: config.ice.turnUsername,
      credential: config.ice.turnCredential,
    });
  }
  return servers;
}
