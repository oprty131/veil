import type { Cache } from "../cache.js";
import { q } from "../db/index.js";

let cache: Cache | null = null;
export function setPresenceCache(c: Cache): void {
  cache = c;
}

type PresenceEntry = { at: number; deviceId: string };
type PresenceMap = { devices: Record<string, number> };

const ttlMs = 60_000;

function key(userId: string): string {
  return "presence:" + userId;
}

async function load(userId: string): Promise<PresenceMap> {
  if (!cache) return { devices: {} };
  const value = await cache.get<PresenceMap | PresenceEntry>(key(userId)).catch(() => null);
  if (!value) return { devices: {} };
  // Upgrade the old single-device shape without dropping the user offline
  // during a rolling deploy.
  if ("devices" in value && value.devices) return { devices: { ...value.devices } };
  if ("deviceId" in value && "at" in value) {
    return { devices: { [value.deviceId]: value.at } };
  }
  return { devices: {} };
}

function prune(devices: Record<string, number>, now = Date.now()): Record<string, number> {
  const out: Record<string, number> = {};
  for (const [device, at] of Object.entries(devices)) {
    if (now - at < ttlMs) out[device] = at;
  }
  return out;
}

async function store(userId: string, devices: Record<string, number>): Promise<void> {
  if (!cache) return;
  const clean = prune(devices);
  if (Object.keys(clean).length === 0) {
    await cache.del(key(userId)).catch(() => undefined);
    return;
  }
  await cache.set(key(userId), { devices: clean } satisfies PresenceMap, Math.ceil(ttlMs / 1000)).catch(() => undefined);
}

/** Mark one foreground device active. Background sockets never call this. */
export async function markOnline(userId: string, deviceId: string): Promise<void> {
  if (!cache) return;
  const presence = await load(userId);
  presence.devices[deviceId] = Date.now();
  await store(userId, presence.devices);
}

/**
 * Remove one device from the active set. Returns true if any other device is
 * still active. Only the last device going away updates users.last_seen_at.
 */
export async function markOffline(userId: string, deviceId?: string): Promise<boolean> {
  if (!cache) return false;
  const presence = await load(userId);
  if (deviceId) delete presence.devices[deviceId];
  else presence.devices = {};
  const devices = prune(presence.devices);
  await store(userId, devices);
  const stillOnline = Object.keys(devices).length > 0;
  if (!stillOnline) {
    await q("update users set last_seen_at = now() where id = $1", [userId]).catch(() => undefined);
  }
  return stillOnline;
}

export async function isOnline(userId: string): Promise<boolean> {
  if (!cache) return false;
  const presence = await load(userId);
  return Object.keys(prune(presence.devices)).length > 0;
}

export async function onlineUsers(userIds: string[]): Promise<string[]> {
  if (!cache || !userIds.length) return [];
  const values = await Promise.all(userIds.map((id) => isOnline(id)));
  return userIds.filter((_, i) => values[i]);
}

export async function presenceWasRenewed(userId: string, deviceId: string): Promise<boolean> {
  if (!cache) return false;
  const presence = await load(userId);
  const at = presence.devices[deviceId] ?? 0;
  return Date.now() - at < ttlMs;
}
