import { createHash } from "node:crypto";
import { gzipSync, gunzipSync } from "node:zlib";
import { existsSync } from "node:fs";
import { unlink } from "node:fs/promises";
import { config, telegramEnabled, telegramGatewayEnabled } from "../config.js";
import { one, q, withAdvisoryLock } from "../db/index.js";
import { downloadFile, sendDocument } from "./telegram.js";
import { storagePath } from "./media.js";
import { uploadToTelegramGateway } from "./telegramGateway.js";
import { signedMediaUrl } from "./signedMedia.js";
import { mkdir } from "node:fs/promises";
import type { Cache } from "../cache.js";

type ArchiveMessage = {
  seq: string;
  id: string;
  senderId: string | null;
  type: string;
  body: Record<string, unknown>;
  createdAt: string;
  attachments: Array<{ id: string; filename: string; mime: string; bytes: number; fileId?: string }>;
};

type SegmentPayload = {
  v: 1;
  conversationId: string;
  fromSeq: string;
  toSeq: string;
  exportedAt: string;
  messages: ArchiveMessage[];
};

export type ArchivableRow = {
  seq: string | number;
  id: string;
  archived_at: Date | string | null;
  archive_segment_id: string | null;
  body: Record<string, unknown>;
};

let cacheRef: Cache | null = null;
export function setArchiveCache(cache: Cache): void {
  cacheRef = cache;
}

export async function invalidateArchivedMessagePages(conversationId: string): Promise<void> {
  if (!cacheRef?.distributed) return;
  await cacheRef.incr("messages:version:" + conversationId, 365 * 24 * 60 * 60).catch(() => undefined);
}

// Uploads may be 50 MB, but the standard Bot API can only download 20 MB via
// getFile. Anything larger would be unreadable after the local copy is dropped.
const MAX_TELEGRAM_BYTES = 20 * 1024 * 1024;

/**
 * Builds a gzipped NDJSON archive for one conversation and ships it to Telegram.
 * Message bodies are replaced by tombstones afterwards - this is what keeps the
 * Postgres database from growing without bound.
 */
export async function archiveConversation(conversationId: string, opts?: { cutoffDays?: number }): Promise<{
  archived: number;
  bytes: number;
  segmentId: string | null;
} | null> {
  if (!telegramEnabled() && !telegramGatewayEnabled()) return null;
  const conv = await one<{ retention_days: number | null; title: string | null }>(
    "select retention_days, title from conversations where id = $1",
    [conversationId],
  );
  if (!conv) return { archived: 0, bytes: 0, segmentId: null };
  const days = opts?.cutoffDays ?? conv.retention_days ?? config.archive.afterDays;

  const rows = await q<{
    seq: string;
    id: string;
    sender_id: string | null;
    type: string;
    body: Record<string, unknown>;
    created_at: Date;
  }>(
    "select seq, id, sender_id, type, body, created_at from messages " +
      "where conversation_id = $1 and archived_at is null and deleted_at is null " +
      "and created_at < now() - make_interval(days => $2) order by seq asc limit $3",
    [conversationId, days, config.archive.batchMessages],
  );
  if (!rows.length) return { archived: 0, bytes: 0, segmentId: null };

  // Build payload, stopping before we exceed Telegram's upload ceiling.
  const messages: ArchiveMessage[] = [];
  let estimated = 0;
  for (const row of rows) {
    const attachments = await q<{
      id: string;
      filename: string;
      mime: string;
      bytes: string;
      storage_key: string;
    }>("select id, filename, mime, bytes, storage_key from attachments where message_id = $1", [row.id]);

    const entry: ArchiveMessage = {
      seq: String(row.seq),
      id: row.id,
      senderId: row.sender_id,
      type: row.type,
      body: row.body ?? {},
      createdAt: new Date(row.created_at).toISOString(),
      attachments: attachments.map((a) => ({
        id: a.id,
        filename: a.filename,
        mime: a.mime,
        bytes: Number(a.bytes),
      })),
    };
    const size = JSON.stringify(entry).length + 2;
    if (messages.length && estimated + size > config.archive.batchBytes) break;
    estimated += size;
    messages.push(entry);
  }
  if (!messages.length) return { archived: 0, bytes: 0, segmentId: null };

  const payload: SegmentPayload = {
    v: 1,
    conversationId,
    fromSeq: messages[0]!.seq,
    toSeq: messages[messages.length - 1]!.seq,
    exportedAt: new Date().toISOString(),
    messages,
  };
  const json = Buffer.from(JSON.stringify(payload), "utf8");
  const gz = gzipSync(json, { level: 6 });
  if (gz.byteLength > MAX_TELEGRAM_BYTES) {
    return { archived: 0, bytes: 0, segmentId: null };
  }
  const sha256 = createHash("sha256").update(gz).digest("hex");
  const filename = "veil-" + conversationId.slice(0, 8) + "-" + payload.fromSeq + "-" + payload.toSeq + ".ndjson.gz";
  let sentMessageId: number;
  let sentFileId: string;
  let sentChatId: string;
  if (telegramEnabled()) {
    const sent = await sendDocument({
      filename,
      bytes: gz,
      mime: "application/gzip",
      caption: "Veil archive · " + (conv.title ?? "chat") + " · seq " + payload.fromSeq + "-" + payload.toSeq,
    });
    sentMessageId = sent.messageId;
    sentFileId = sent.fileId;
    sentChatId = sent.chatId;
  } else {
    // Use the already-running local MTProto gateway. This avoids requiring a
    // separate Bot API token and keeps archive bytes on the local Telegram
    // server, not on Oracle.
    const dir = storagePath("archive");
    await mkdir(dir, { recursive: true }).catch(() => undefined);
    const temp = dir + "/" + filename;
    await (await import("node:fs/promises")).writeFile(temp, gz);
    try {
      const sent = await uploadToTelegramGateway({
        path: temp, filename, mime: "application/gzip", bytes: gz.byteLength,
        attachmentId: "archive-" + sha256.slice(0, 32),
      });
      sentMessageId = sent.messageId;
      sentFileId = "tg:" + sent.botId + ":" + sent.messageId;
      sentChatId = "gateway";
    } finally {
      await unlink(temp).catch(() => undefined);
    }
  }

  const segment = await one<{ id: string }>(
    "insert into archive_segments (conversation_id, from_seq, to_seq, message_count, bytes, sha256, telegram_message_id, telegram_file_id, telegram_chat_id) " +
      "values ($1,$2,$3,$4,$5,$6,$7,$8,$9) returning id",
    [
      conversationId,
      payload.fromSeq,
      payload.toSeq,
      messages.length,
      gz.byteLength,
      sha256,
      sentMessageId,
      sentFileId,
      sentChatId,
    ],
  );
  if (!segment) throw new Error("failed to record archive segment");

  // Media: move binaries to Telegram and drop the local copy.
  let archivedAttachments = 0;
  if (config.archive.archiveMedia) {
    for (const msg of messages) {
      const full = await q<{ id: string; storage_key: string; filename: string; mime: string; bytes: string }>(
        "select id, storage_key, filename, mime, bytes from attachments where message_id = $1 and telegram_file_id is null",
        [msg.id],
      );
      for (const att of full) {
        if (Number(att.bytes) > MAX_TELEGRAM_BYTES) continue;
        const filePath = storagePath(att.storage_key);
        if (!existsSync(filePath)) continue;
        try {
          const { readFile } = await import("node:fs/promises");
          const bytes = await readFile(filePath);
          if (telegramEnabled()) {
            const media = await sendDocument({
              filename: att.filename,
              bytes,
              mime: att.mime,
              caption: "Veil media · " + att.id,
            });
            await q("update attachments set telegram_file_id = $1, archived_at = now() where id = $2", [
              media.fileId,
              att.id,
            ]);
          } else {
            const sent = await uploadToTelegramGateway({
              path: filePath, filename: att.filename, mime: att.mime, bytes: Number(att.bytes),
              attachmentId: att.id.slice(0, 32),
            });
            const key = "tg:" + sent.botId + ":" + sent.messageId;
            await q("update attachments set storage='telegram', storage_key=$1, archived_at=now() where id=$2", [
              key,
              att.id,
            ]);
          }
          await unlink(filePath).catch(() => undefined);
          archivedAttachments += 1;
        } catch (err) {
          console.error("[archive] media upload failed", att.id, (err as Error).message);
        }
      }
    }
  }

  await q(
    "update messages set archived_at = now(), archive_segment_id = $1, body = jsonb_build_object('archived', true) " +
      "where conversation_id = $2 and seq >= $3 and seq <= $4 and archived_at is null",
    [segment.id, conversationId, payload.fromSeq, payload.toSeq],
  );
  await invalidateArchivedMessagePages(conversationId);

  return { archived: messages.length, bytes: gz.byteLength, segmentId: segment.id };
}

export async function runArchiveCycle(): Promise<{ conversations: number; messages: number; bytes: number }> {
  if (!telegramEnabled() && !telegramGatewayEnabled()) {
    return { conversations: 0, messages: 0, bytes: 0 };
  }
  const result = await withAdvisoryLock("veil-archive", async () => {
    const due = await q<{ conversation_id: string }>(
      "select distinct m.conversation_id from messages m join conversations c on c.id = m.conversation_id " +
        "where m.archived_at is null and m.deleted_at is null " +
        "and m.created_at < now() - make_interval(days => coalesce(c.retention_days, $1)) limit 25",
      [config.archive.afterDays],
    );
    let conversations = 0;
    let messages = 0;
    let bytes = 0;
    for (const row of due) {
      try {
        const res = await archiveConversation(row.conversation_id);
        if (res && res.archived > 0) {
          conversations += 1;
          messages += res.archived;
          bytes += res.bytes;
        }
      } catch (err) {
        console.error("[archive] conversation failed", row.conversation_id, (err as Error).message);
      }
    }
    if (conversations > 0) {
      await q(
        "insert into archive_runs (finished_at, conversations, messages_archived, bytes) values (now(), $1, $2, $3)",
        [conversations, messages, bytes],
      );
    }
    return { conversations, messages, bytes };
  });
  return result ?? { conversations: 0, messages: 0, bytes: 0 };
}

async function loadSegment(segmentId: string, fileId: string): Promise<SegmentPayload | null> {
  const cacheKey = "segment:" + segmentId;
  if (cacheRef) {
    const cached = await cacheRef.get<SegmentPayload>(cacheKey).catch(() => null);
    if (cached) return cached;
  }
  try {
    let gz: Buffer;
    if (fileId.startsWith("tg:") && telegramGatewayEnabled()) {
      const signed = signedMediaUrl({
        id: segmentId,
        storageKey: fileId,
        mime: "application/gzip",
        filename: "archive.ndjson.gz",
        kind: "file",
      });
      if (signed.startsWith("/v1/media/")) throw new Error("archive delivery is not configured");
      const response = await fetch(signed);
      if (!response.ok) throw new Error("archive media read failed: " + response.status);
      gz = Buffer.from(await response.arrayBuffer());
    } else {
      gz = await downloadFile(fileId);
    }
    const payload = JSON.parse(gunzipSync(gz).toString("utf8")) as SegmentPayload;
    if (cacheRef) await cacheRef.set(cacheKey, payload, 3600).catch(() => undefined);
    return payload;
  } catch (err) {
    console.error("[archive] segment download failed", segmentId, (err as Error).message);
    return null;
  }
}

/**
 * Re-hydrates message bodies for rows whose payload now lives in Telegram.
 * Called transparently on history reads so clients never see tombstones.
 */
export async function hydrateArchived<T extends ArchivableRow>(rows: T[]): Promise<T[]> {
  const archived = rows.filter((r) => r.archived_at && r.archive_segment_id);
  if (!archived.length || (!telegramEnabled() && !telegramGatewayEnabled())) return rows;

  const bySegment = new Map<string, T[]>();
  for (const row of archived) {
    const segId = row.archive_segment_id!;
    const list = bySegment.get(segId) ?? [];
    list.push(row);
    bySegment.set(segId, list);
  }

  const segmentIds = [...bySegment.keys()];
  const segments = await q<{ id: string; telegram_file_id: string | null }>(
    "select id, telegram_file_id from archive_segments where id = any($1::uuid[])",
    [segmentIds],
  );
  const fileIds = new Map(segments.map((s) => [s.id, s.telegram_file_id]));

  await Promise.all(
    [...bySegment.entries()].map(async ([segmentId, segmentRows]) => {
      const fileId = fileIds.get(segmentId);
      if (!fileId) return;
      const payload = await loadSegment(segmentId, fileId);
      if (!payload) return;
      const bodies = new Map(payload.messages.map((m) => [m.seq, m.body]));
      for (const row of segmentRows) {
        const body = bodies.get(String(row.seq));
        if (body) row.body = body;
      }
    }),
  );
  return rows;
}

export async function archiveStats(conversationId: string): Promise<{
  archivedMessages: number;
  segments: number;
  archivedBytes: number;
  pendingMessages: number;
  localAttachmentBytes: number;
  telegramBytes: number;
}> {
  const stats = await one<{
    archived_messages: string;
    segments: string;
    archived_bytes: string;
    local_bytes: string;
    telegram_bytes: string;
  }>(
    "select " +
      "(select count(*) from messages where conversation_id = $1 and archived_at is not null) as archived_messages, " +
      "(select count(*) from archive_segments where conversation_id = $1) as segments, " +
      "(select coalesce(sum(bytes),0) from archive_segments where conversation_id = $1) as archived_bytes, " +
      "(select coalesce(sum(a.bytes),0) from attachments a join messages m on m.id = a.message_id where m.conversation_id = $1 and a.telegram_file_id is null) as local_bytes, " +
      "(select coalesce(sum(a.bytes),0) from attachments a join messages m on m.id = a.message_id where m.conversation_id = $1 and a.telegram_file_id is not null) as telegram_bytes",
    [conversationId],
  );
  const pending = await one<{ count: string }>(
    "select count(*) from messages m join conversations c on c.id = m.conversation_id " +
      "where m.conversation_id = $1 and m.archived_at is null and m.deleted_at is null " +
      "and m.created_at < now() - make_interval(days => coalesce(c.retention_days, $2))",
    [conversationId, config.archive.afterDays],
  );
  return {
    archivedMessages: Number(stats?.archived_messages ?? 0),
    segments: Number(stats?.segments ?? 0),
    archivedBytes: Number(stats?.archived_bytes ?? 0),
    pendingMessages: Number(pending?.count ?? 0),
    localAttachmentBytes: Number(stats?.local_bytes ?? 0),
    telegramBytes: Number(stats?.telegram_bytes ?? 0),
  };
}
