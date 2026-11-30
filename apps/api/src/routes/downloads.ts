import { createReadStream } from "node:fs";
import { stat } from "node:fs/promises";
import type { FastifyInstance, FastifyReply } from "fastify";
import { b2Enabled, config } from "../config.js";
import { notFound, unavailable } from "../errors.js";
import path from "node:path";
import { b2Get } from "../storage/b2.js";

type Release = {
  key?: string;
  size: number;
  sha256: string;
  type: string;
  filename: string;
  cacheControl?: string;
  content?: string;
};

const checksums = [
  "9d437c36adbcecc197b8b0cdb0255447da6803171162ec06ec25e2343a3e37e9  Veil-android.apk",
  "909a424e22ba04c99c3cef6dd88ee8d71ba081713183406c1ed31f2b0735fcf9  Veil-iOS.ipa",
  "b1d5c4ac98f0137703cae8636120a1d5e2f1ce1066d6f7cf46c155c9cb4d7479  Veil-macOS-arm64.dmg",
  "753098296153273a8268302e30a8fdd034e1b6c2ec60daf96972f9c11eedd492  Veil-macOS-x64.dmg",
  "5b02491d558410651fa2f2767753af746bf5d58ebd004d1b2765cb66d01bc14d  Veil-Windows-x64.exe",
  "2793b7ae195ba7c4ae1353614fd47f8bb79edc4f534fb66a06d6b21b67a8c81b  Veil-Windows-arm64.exe",
].join("\n") + "\n";

const releases: Record<string, Release> = {
  "Veil-android.apk": {
    key: "downloads/Veil-android.apk",
    size: 86420040,
    sha256: "9d437c36adbcecc197b8b0cdb0255447da6803171162ec06ec25e2343a3e37e9",
    type: "application/vnd.android.package-archive",
    filename: "Veil-android.apk",
    cacheControl: "public, max-age=31536000, immutable",
  },
  "Veil-iOS.ipa": {
    key: "downloads/Veil-iOS.ipa",
    size: 10708503,
    sha256: "909a424e22ba04c99c3cef6dd88ee8d71ba081713183406c1ed31f2b0735fcf9",
    type: "application/octet-stream",
    filename: "Veil-iOS.ipa",
    cacheControl: "public, max-age=31536000, immutable",
  },
  "Veil-macOS-arm64.dmg": {
    key: "downloads/Veil-macOS-arm64.dmg",
    size: 19686945,
    sha256: "b1d5c4ac98f0137703cae8636120a1d5e2f1ce1066d6f7cf46c155c9cb4d7479",
    type: "application/x-apple-diskimage",
    filename: "Veil-macOS-arm64.dmg",
    cacheControl: "public, max-age=31536000, immutable",
  },
  "Veil-macOS-x64.dmg": {
    key: "downloads/Veil-macOS-x64.dmg",
    size: 19956565,
    sha256: "753098296153273a8268302e30a8fdd034e1b6c2ec60daf96972f9c11eedd492",
    type: "application/x-apple-diskimage",
    filename: "Veil-macOS-x64.dmg",
    cacheControl: "public, max-age=31536000, immutable",
  },
  "Veil-Windows-x64.exe": {
    key: "downloads/Veil-Windows-x64.exe",
    size: 53651440,
    sha256: "5b02491d558410651fa2f2767753af746bf5d58ebd004d1b2765cb66d01bc14d",
    type: "application/vnd.microsoft.portable-executable",
    filename: "Veil-Windows-x64.exe",
    cacheControl: "public, max-age=31536000, immutable",
  },
  "Veil-Windows-arm64.exe": {
    key: "downloads/Veil-Windows-arm64.exe",
    size: 48074366,
    sha256: "2793b7ae195ba7c4ae1353614fd47f8bb79edc4f534fb66a06d6b21b67a8c81b",
    type: "application/vnd.microsoft.portable-executable",
    filename: "Veil-Windows-arm64.exe",
    cacheControl: "public, max-age=31536000, immutable",
  },
  "SHA256SUMS.txt": {
    size: Buffer.byteLength(checksums),
    sha256: "",
    type: "text/plain; charset=utf-8",
    filename: "SHA256SUMS.txt",
    cacheControl: "public, max-age=3600",
    content: checksums,
  },
};

function headers(reply: FastifyReply, release: Release): void {
  reply.header("cache-control", release.cacheControl ?? "public, max-age=86400");
  reply.header("content-disposition", "attachment; filename=\"" + release.filename + "\"");
  reply.header("x-content-type-options", "nosniff");
  if (release.sha256) reply.header("x-checksum-sha256", release.sha256);
}

export function registerDownloadRoutes(app: FastifyInstance): void {
  app.get("/downloads/:name", async (req, reply) => {
    const requested = (req.params as { name: string }).name;
    // Edge caches keep release files for a year, so the site links carry a
    // version in the filename. Strip it back to the stored release name.
    const versioned = /^(.*)-\d+\.\d+\.\d+(\.[A-Za-z0-9]+)$/.exec(requested);
    const base = versioned ? (versioned[1] ?? "") + (versioned[2] ?? "") : "";
    const name = base && releases[base] ? base : requested;
    const release = releases[name];
    if (!release) throw notFound("Download not found");
    headers(reply, release);
    reply.type(release.type);

    if (release.content !== undefined) {
      reply.header("content-length", String(Buffer.byteLength(release.content)));
      return reply.send(release.content);
    }
    if (!release.key) throw unavailable("Download storage is not configured");

    // Instabox keeps release files on its local disk. This keeps big downloads
    // off Oracle and off B2 (whose free download cap can be exhausted), while
    // the dl.peeky.cc Worker still provides the Cloudflare edge cache.
    const local = path.resolve(config.downloadsDir, release.key);
    const localStat = await stat(local).catch(() => null);
    if (localStat?.isFile()) {
      reply.header("accept-ranges", "bytes");
      const range = req.headers.range;
      const match = typeof range === "string" ? /^bytes=(\d*)-(\d*)$/.exec(range) : null;
      if (match) {
        const size = localStat.size;
        let start = match[1] ? Number(match[1]) : size - Number(match[2] || 0);
        let end = match[1] && match[2] ? Number(match[2]) : size - 1;
        if (!Number.isFinite(start) || !Number.isFinite(end) || start < 0 || start > end || start >= size) {
          reply.code(416).header("content-range", "bytes */" + size);
          return reply.send();
        }
        end = Math.min(end, size - 1);
        reply.code(206);
        reply.header("content-range", "bytes " + start + "-" + end + "/" + size);
        reply.header("content-length", String(end - start + 1));
        return reply.send(createReadStream(local, { start, end }));
      }
      reply.header("content-length", String(localStat.size));
      return reply.send(createReadStream(local));
    }
    if (!b2Enabled()) throw unavailable("Download storage is not configured");

    try {
      const object = await b2Get(release.key);
      if (object.contentLength) reply.header("content-length", String(object.contentLength));
      return reply.send(object.body);
    } catch (err) {
      req.log.error({ err, name }, "release download fetch failed");
      throw unavailable("Download storage is temporarily unavailable");
    }
  });
}