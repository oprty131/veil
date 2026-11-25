import pg from "pg";
import { config, loadPgCa } from "../config.js";

const { Pool, types } = pg;

// bigint -> string so seq values survive JSON without precision loss.
types.setTypeParser(20, (v: string) => v);
// numeric -> number
types.setTypeParser(1700, (v: string) => Number(v));

export const pool = new Pool({
  connectionString: config.databaseUrl,
  max: Number(process.env.PG_POOL_MAX ?? 12),
  idleTimeoutMillis: 30_000,
  connectionTimeoutMillis: 15_000,
  ssl: (() => {
    const ca = loadPgCa();
    if (!ca) return undefined;
    const host = new URL(config.databaseUrl.replace(/^postgres(ql)?:\/\//, "http://")).hostname;
    const isIp = /^[0-9.]+$/.test(host) || host.includes(":");
    return { ca, rejectUnauthorized: true, ...(isIp ? {} : { servername: host }) };
  })(),
});

pool.on("error", (err) => {
  console.error("[db] idle client error", err);
});

export type Row = Record<string, unknown>;

export async function q<T extends Row = Row>(sql: string, params: unknown[] = []): Promise<T[]> {
  const res = await pool.query(sql, params);
  return res.rows as T[];
}

export async function one<T extends Row = Row>(sql: string, params: unknown[] = []): Promise<T | null> {
  const rows = await q<T>(sql, params);
  return rows[0] ?? null;
}

export async function exec(sql: string, params: unknown[] = []): Promise<number> {
  const res = await pool.query(sql, params);
  return res.rowCount ?? 0;
}

export type Tx = {
  q: <T extends Row = Row>(sql: string, params?: unknown[]) => Promise<T[]>;
  one: <T extends Row = Row>(sql: string, params?: unknown[]) => Promise<T | null>;
  exec: (sql: string, params?: unknown[]) => Promise<number>;
};

export async function tx<T>(fn: (t: Tx) => Promise<T>): Promise<T> {
  const client = await pool.connect();
  const t: Tx = {
    q: async (sql, params = []) => (await client.query(sql, params)).rows as never,
    one: async (sql, params = []) => {
      const rows = (await client.query(sql, params)).rows;
      return (rows[0] ?? null) as never;
    },
    exec: async (sql, params = []) => (await client.query(sql, params)).rowCount ?? 0,
  };
  try {
    await client.query("BEGIN");
    const result = await fn(t);
    await client.query("COMMIT");
    return result;
  } catch (err) {
    try {
      await client.query("ROLLBACK");
    } catch {
      /* connection may be gone */
    }
    throw err;
  } finally {
    client.release();
  }
}

export async function withAdvisoryLock<T>(name: string, fn: () => Promise<T>): Promise<T | null> {
  const lock = await one<{ locked: boolean }>("select pg_try_advisory_lock(hashtext($1)) as locked", [name]);
  if (!lock?.locked) return null;
  try {
    return await fn();
  } finally {
    await q("select pg_advisory_unlock(hashtext($1))", [name]);
  }
}

export async function closeDb(): Promise<void> {
  await pool.end();
}
