import { createReadStream } from "node:fs";
import { stat, unlink } from "node:fs/promises";
import { b2Enabled } from "../src/config.js";
import { pool } from "../src/db/index.js";
import { b2Delete, b2Put } from "../src/storage/b2.js";
import { storagePath } from "../src/services/media.js";

/**
 * Move every attachment still stored on the application disk into Backblaze B2.
 *
 * The database row is switched to storage='b2' only after the object upload
 * succeeds, so a failed run leaves the local copy and the row untouched.
 * Local files are removed only after the row update, making the migration
 * resumable.
 */

type LocalRow = {
  id: string;
  storage_key: string;
  mime: string;
  bytes: string;
};

const CONCURRENCY = 4;
const dryRun = process.argv.includes("--dry-run");

async function migrate(row: LocalRow): Promise<"moved" | "missing" | "failed"> {
  const absolute = storagePath(row.storage_key);
  let size: number;
  try {
    size = (await stat(absolute)).size;
  } catch {
    console.warn("[migrate] local file missing", row.id, row.storage_key);
    return "missing";
  }
  if (size === 0) {
    console.warn("[migrate] local file empty", row.id, row.storage_key);
    return "missing";
  }
  if (dryRun) {
    console.log("[migrate] would move", row.id, row.storage_key, size);
    return "moved";
  }

  try {
    await b2Put(row.storage_key, createReadStream(absolute), row.mime || "application/octet-stream", size);
  } catch (err) {
    console.error("[migrate] B2 upload failed", row.id, row.storage_key, err);
    return "failed";
  }

  try {
    await pool.query("update attachments set storage='b2' where id=$1 and storage='local'", [row.id]);
  } catch (err) {
    console.error("[migrate] database update failed; removing uploaded object", row.id, err);
    await b2Delete(row.storage_key).catch(() => undefined);
    return "failed";
  }

  await unlink(absolute).catch((err) => {
    // The row now points at B2; a stale local copy is harmless but worth noting.
    console.warn("[migrate] could not remove local copy", row.id, err);
  });
  console.log("[migrate] moved", row.id, row.storage_key, size);
  return "moved";
}

async function main(): Promise<void> {
  if (!b2Enabled()) throw new Error("Backblaze B2 is not configured; set B2_* first");
  const { rows } = await pool.query<LocalRow>(
    "select id, storage_key, mime, bytes::text from attachments where storage='local' order by created_at",
  );
  console.log("[migrate] local attachments", rows.length, dryRun ? "(dry run)" : "");

  let moved = 0;
  let missing = 0;
  let failed = 0;
  let cursor = 0;

  async function worker(): Promise<void> {
    for (;;) {
      const index = cursor++;
      if (index >= rows.length) return;
      const row = rows[index];
      if (!row) return;
      const result = await migrate(row);
      if (result === "moved") moved += 1;
      else if (result === "missing") missing += 1;
      else failed += 1;
    }
  }

  await Promise.all(Array.from({ length: Math.min(CONCURRENCY, rows.length) }, () => worker()));
  console.log("[migrate] summary", { moved, missing, failed });
  await pool.end();
  if (failed > 0) process.exitCode = 1;
}

main().catch(async (err) => {
  console.error("[migrate] fatal", err);
  await pool.end().catch(() => undefined);
  process.exitCode = 1;
});
