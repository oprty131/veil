import type { Cache } from "../cache.js";
import { q } from "../db/index.js";

let cache: Cache | null = null;
export function setPresenceCache(c: Cache): void {
  cache = c;
}

export async function markOnline(userId: string, deviceId: string): Promise<void> {
  if (!cache) return;
  await cache.set("presence:" + userId, { at: Date.now(), deviceId }, 90).catch(() => undefined);
}

export async function markOffline(userId: string): Promise<void> {
  if (!cache) return;
  await cache.del("presence:" + userId).catch(() => undefined);
  await q("update users set last_seen_at = now() where id = $1", [userId]).catch(() => undefined);
}

export async function isOnline(userId: string): Promise<boolean> {
  if (!cache) return false;
  const v = await cache.get<{ at: number }>("presence:" + userId).catch(() => null);
  return Boolean(v && Date.now() - v.at < 90_000);
}

export async function onlineUsers(userIds: string[]): Promise<string[]> {
  if (!cache || !userIds.length) return [];
  const values = await Promise.all(userIds.map((id) => cache!.get<{ at: number }>("presence:" + id).catch(() => null)));
  return userIds.filter((_, i) => Boolean(values[i] && Date.now() - values[i]!.at < 90_000));
}
