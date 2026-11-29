import { readdirSync, readFileSync } from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { closeDb, pool } from "./index.js";

const here = path.dirname(fileURLToPath(import.meta.url));
const migrationsDir = path.resolve(here, "migrations");

export async function migrate(): Promise<string[]> {
  const client = await pool.connect();
  const applied: string[] = [];
  try {
    await client.query("select pg_advisory_lock(hashtext('veil-migrations'))");
    await client.query(
      "create table if not exists schema_migrations (name text primary key, applied_at timestamptz not null default now())",
    );
    const done = new Set((await client.query("select name from schema_migrations")).rows.map((r) => r.name as string));
    const files = readdirSync(migrationsDir).filter((f) => f.endsWith(".sql")).sort();
    for (const file of files) {
      if (done.has(file)) continue;
      const sql = readFileSync(path.join(migrationsDir, file), "utf8");
      await client.query("begin");
      try {
        await client.query(sql);
        await client.query("insert into schema_migrations (name) values ($1)", [file]);
        await client.query("commit");
        applied.push(file);
      } catch (err) {
        await client.query("rollback");
        throw new Error("Migration " + file + " failed: " + (err as Error).message);
      }
    }
  } finally {
    await client.query("select pg_advisory_unlock(hashtext('veil-migrations'))").catch(() => undefined);
    client.release();
  }
  return applied;
}

// Bundling puts this module's code inside dist/index.js, where the old
// argv[1] comparison was always true: the API then closed its own pool right
// after migrating. The CLI path is now explicit.
const invokedDirectly = process.env.VEIL_MIGRATE_CLI === "1";
if (invokedDirectly) {
  migrate()
    .then(async (applied) => {
      console.log(applied.length ? "applied: " + applied.join(", ") : "database is up to date");
      await closeDb();
    })
    .catch(async (err) => {
      console.error(err);
      await closeDb();
      process.exit(1);
    });
}
