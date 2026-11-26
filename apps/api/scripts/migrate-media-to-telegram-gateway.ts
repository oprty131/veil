import { createWriteStream, existsSync, statSync } from "node:fs";
import { mkdtemp, rm, unlink } from "node:fs/promises";
import { tmpdir } from "node:os";
import path from "node:path";
import { pipeline } from "node:stream/promises";
import { one, q } from "../src/db/index.js";
import { b2Delete, b2Get } from "../src/storage/b2.js";
import { storagePath } from "../src/services/media.js";
import { uploadToTelegramGateway } from "../src/services/telegramGateway.js";

type Row = {
  id: string;
  storage: string;
  storage_key: string;
  kind: "image" | "video" | "audio" | "file";
  filename: string;
  mime: string;
  bytes: string;
  telegram_file_id: string | null;
};

/**
 * Move local files and legacy B2 objects into the MTProto Telegram gateway.
 * B2 is only touched while the Telegram gateway is the active media store. The
 * download is staged in the OS temp directory, deleted immediately after the
 * upload, and the B2 object is removed only after the database row commits.
 */
async function downloadB2(key: string): Promise<{ file: string; dir: string }> {
  const dir = await mkdtemp(path.join(tmpdir(), "veil-b2-migrate-"));
  const file = path.join(dir, "media");
  try {
    const object = await b2Get(key);
    await pipeline(object.body, createWriteStream(file));
    return { file, dir };
  } catch (err) {
    await rm(dir, { recursive: true, force: true });
    throw err;
  }
}

const rows = await q<Row>(
  "select id, storage, storage_key, kind, filename, mime, bytes, telegram_file_id " +
    "from attachments where storage <> 'telegram' order by storage, kind, filename",
);

let migrated = 0;
let skipped = 0;
let failed = 0;
for (const row of rows) {
  let local = storagePath(row.storage_key);
  let stagedDir: string | null = null;
  if (!existsSync(local) && row.storage === "b2") {
    try {
      const staged = await downloadB2(row.storage_key);
      local = staged.file;
      stagedDir = staged.dir;
    } catch (err) {
      failed += 1;
      console.error("failed", row.id, row.filename, "B2 download:", (err as Error).message);
      continue;
    }
  }
  if (!existsSync(local)) {
    skipped += 1;
    console.log("skip", row.id, row.storage, row.kind, row.filename, "no local copy");
    continue;
  }
  const size = statSync(local).size;
  if (size !== Number(row.bytes)) {
    failed += 1;
    console.error("size mismatch", row.id, size, row.bytes);
    if (stagedDir) await rm(stagedDir, { recursive: true, force: true });
    continue;
  }
  try {
    const sent = await uploadToTelegramGateway({
      path: local,
      filename: row.filename,
      mime: row.mime,
      bytes: size,
      attachmentId: row.id,
    });
    await one(
      "update attachments set storage = 'telegram', storage_key = $2, telegram_file_id = null where id = $1",
      [row.id, "tg:" + sent.botId + ":" + sent.messageId],
    );
    if (stagedDir) await rm(stagedDir, { recursive: true, force: true });
    else await unlink(local).catch(() => undefined);
    if (row.storage === "b2") await b2Delete(row.storage_key).catch(() => undefined);
    migrated += 1;
    console.log("migrated", row.id, row.filename, "->", "tg:" + sent.botId + ":" + sent.messageId);
  } catch (err) {
    failed += 1;
    console.error("failed", row.id, row.filename, (err as Error).message);
    if (stagedDir) await rm(stagedDir, { recursive: true, force: true });
  }
}

console.log(JSON.stringify({ migrated, skipped, failed, total: rows.length }));
if (failed) process.exitCode = 1;