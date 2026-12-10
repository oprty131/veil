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
  "a4e325232f0d7b1d9b98b032236161ca1dc3465433e1ea86d302de236dcabf23  Veil-android.apk",
  "a5fad0fcc80e6aeea9eac863f30af4d73dedd48836462fff1e0c605f60f72a97  Veil-iOS.ipa",
  "d818b58ff6c865ddff18b67db94740deddb80f128e519aeebbde79d33401cdf4  Veil-macOS-arm64.dmg",
  "3702d56336e750cae496b5ed203acad9c32c50837a12088f2450285d6ce97867  Veil-macOS-x64.dmg",
  "71cb0f3e298b47ab8fc1a13247a7c08792e4847a727b986592aa16a3d501f09b  Veil-Windows-x64.exe",
  "d5ab445544f305c0da01e92e1c4ab920d8f2556612515bc24979248d98070a41  Veil-Windows-arm64.exe",
].join("\n") + "\n";

const releases: Record<string, Release> = {
  "Veil-android.apk": {
    key: "downloads/Veil-android.apk",
    size: 18254441,
    sha256: "a4e325232f0d7b1d9b98b032236161ca1dc3465433e1ea86d302de236dcabf23",
    type: "application/vnd.android.package-archive",
    filename: "Veil-android.apk",
    cacheControl: "public, max-age=31536000, immutable",
  },
  "Veil-iOS.ipa": {
    key: "downloads/Veil-iOS.ipa",
    size: 11386944,
    sha256: "a5fad0fcc80e6aeea9eac863f30af4d73dedd48836462fff1e0c605f60f72a97",
    type: "application/octet-stream",
    filename: "Veil-iOS.ipa",
    cacheControl: "public, max-age=31536000, immutable",
  },
  "Veil-macOS-arm64.dmg": {
    key: "downloads/Veil-macOS-arm64.dmg",
    size: 20241832,
    sha256: "d818b58ff6c865ddff18b67db94740deddb80f128e519aeebbde79d33401cdf4",
    type: "application/x-apple-diskimage",
    filename: "Veil-macOS-arm64.dmg",
    cacheControl: "public, max-age=31536000, immutable",
  },
  "Veil-macOS-x64.dmg": {
    key: "downloads/Veil-macOS-x64.dmg",
    size: 20404664,
    sha256: "3702d56336e750cae496b5ed203acad9c32c50837a12088f2450285d6ce97867",
    type: "application/x-apple-diskimage",
    filename: "Veil-macOS-x64.dmg",
    cacheControl: "public, max-age=31536000, immutable",
  },
  "Veil-Windows-x64.exe": {
    key: "downloads/Veil-Windows-x64.exe",
    size: 53132296,
    sha256: "71cb0f3e298b47ab8fc1a13247a7c08792e4847a727b986592aa16a3d501f09b",
    type: "application/vnd.microsoft.portable-executable",
    filename: "Veil-Windows-x64.exe",
    cacheControl: "public, max-age=31536000, immutable",
  },
  "Veil-Windows-arm64.exe": {
    key: "downloads/Veil-Windows-arm64.exe",
    size: 47576040,
    sha256: "d5ab445544f305c0da01e92e1c4ab920d8f2556612515bc24979248d98070a41",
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