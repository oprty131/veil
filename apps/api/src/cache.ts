import { EventEmitter } from "node:events";
import { Redis } from "ioredis";
import { config, loadValkeyCa } from "./config.js";
import type { WsServerFrame } from "@veil/protocol";

export type BusMessage = { userIds: string[]; frame: WsServerFrame };

export interface Cache {
  readonly distributed: boolean;
  get<T>(key: string): Promise<T | null>;
  set(key: string, value: unknown, ttlSec: number): Promise<void>;
  del(key: string): Promise<void>;
  incr(key: string, ttlSec: number): Promise<number>;
  publish(msg: BusMessage): Promise<void>;
  onBus(handler: (msg: BusMessage) => void): void;
  close(): Promise<void>;
}

const PREFIX = config.valkeyPrefix;

class MemoryCache implements Cache {
  readonly distributed = false;
  private store = new Map<string, { value: unknown; expiresAt: number }>();
  private emitter = new EventEmitter();

  private sweep(): void {
    const now = Date.now();
    if (this.store.size < 5000) return;
    for (const [key, entry] of this.store) if (entry.expiresAt <= now) this.store.delete(key);
  }

  async get<T>(key: string): Promise<T | null> {
    const entry = this.store.get(key);
    if (!entry) return null;
    if (entry.expiresAt <= Date.now()) {
      this.store.delete(key);
      return null;
    }
    return entry.value as T;
  }

  async set(key: string, value: unknown, ttlSec: number): Promise<void> {
    this.sweep();
    this.store.set(key, { value, expiresAt: Date.now() + ttlSec * 1000 });
  }

  async del(key: string): Promise<void> {
    this.store.delete(key);
  }

  async incr(key: string, ttlSec: number): Promise<number> {
    const current = (await this.get<number>(key)) ?? 0;
    const next = current + 1;
    if (current === 0) this.store.set(key, { value: next, expiresAt: Date.now() + ttlSec * 1000 });
    else {
      const entry = this.store.get(key);
      if (entry) entry.value = next;
    }
    return next;
  }

  async publish(msg: BusMessage): Promise<void> {
    this.emitter.emit("bus", msg);
  }

  onBus(handler: (msg: BusMessage) => void): void {
    this.emitter.on("bus", handler);
  }

  async close(): Promise<void> {
    this.store.clear();
    this.emitter.removeAllListeners();
  }
}

class ValkeyCache implements Cache {
  readonly distributed = true;
  private pub: Redis;
  private sub: Redis;
  private handler: ((msg: BusMessage) => void) | null = null;

  constructor(pub: Redis, sub: Redis) {
    this.pub = pub;
    this.sub = sub;
    this.sub.on("message", (channel: string, payload: string) => {
      if (channel !== PREFIX + ":bus") return;
      try {
        const msg = JSON.parse(payload) as BusMessage;
        if (Array.isArray(msg.userIds) && msg.frame) this.handler?.(msg);
      } catch {
        /* ignore malformed bus payloads */
      }
    });
  }

  private key(key: string): string {
    return PREFIX + ":" + key;
  }

  async get<T>(key: string): Promise<T | null> {
    const raw = await this.pub.get(this.key(key));
    if (!raw) return null;
    try {
      return JSON.parse(raw) as T;
    } catch {
      return null;
    }
  }

  async set(key: string, value: unknown, ttlSec: number): Promise<void> {
    await this.pub.set(this.key(key), JSON.stringify(value), "EX", ttlSec);
  }

  async del(key: string): Promise<void> {
    await this.pub.del(this.key(key));
  }

  async incr(key: string, ttlSec: number): Promise<number> {
    const k = this.key(key);
    const value = await this.pub.incr(k);
    if (value === 1) await this.pub.expire(k, ttlSec);
    return value;
  }

  async publish(msg: BusMessage): Promise<void> {
    await this.pub.publish(PREFIX + ":bus", JSON.stringify(msg));
  }

  onBus(handler: (msg: BusMessage) => void): void {
    this.handler = handler;
    void this.sub.subscribe(PREFIX + ":bus").catch((err) => console.error("[cache] subscribe failed", err.message));
  }

  async close(): Promise<void> {
    await Promise.allSettled([this.pub.quit(), this.sub.quit()]);
  }
}

export async function createCache(): Promise<Cache> {
  if (!config.valkeyUrl) {
    console.warn("[cache] VALKEY_URL not set - using in-process adapter (single instance only)");
    return new MemoryCache();
  }
  const ca = loadValkeyCa();
  const options = {
    lazyConnect: true,
    connectTimeout: 10_000,
    maxRetriesPerRequest: 2,
    keepAlive: 15_000,
    ...(ca ? { tls: { ca } } : {}),
  } as const;
  const pub = new Redis(config.valkeyUrl, options);
  const sub = new Redis(config.valkeyUrl, options);
  for (const client of [pub, sub]) {
    client.on("error", (err) => console.error("[cache] valkey error:", err.message));
  }
  try {
    await Promise.all([pub.connect(), sub.connect()]);
    await pub.ping();
    console.log("[cache] connected to Valkey");
    return new ValkeyCache(pub, sub);
  } catch (err) {
    console.error("[cache] Valkey unavailable, falling back to memory:", (err as Error).message);
    pub.disconnect();
    sub.disconnect();
    return new MemoryCache();
  }
}
