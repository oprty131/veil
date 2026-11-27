import { createReadStream } from "node:fs";
import { stat } from "node:fs/promises";
import type { FastifyInstance, FastifyReply } from "fastify";
import { b2Enabled } from "../config.js";
import { notFound, unavailable } from "../errors.js";
import { storagePath } from "../services/media.js";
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
  "a1c74dbe65f778319e90c6749a9e2cb8a9f73aebdb9d8bdac31d8d8702869a1a  Veil-android.apk",
  "f8d0cfbd38800d6ebded35a016bbfa15b10005f57447c90e3eb8cbe9b9fdcf26  Veil-iOS.ipa",
  "e92587d7e3a6a71d7722ea7c64ab809c2ba7626a1930335112494a77f2b7495c  Veil-macOS-arm64.dmg",
  "6e79837159834ec1a3da5e69383c48c9fced4a5714c9735b401eb68e8d437782  Veil-macOS-x64.dmg",
  "0a0f63e2abad53b3629e2b63210a0e4cbcb82e20bd62611f6d819dd766a28fbc  Veil-Windows-x64.exe",
  "ff42c49d5cd084da882a2726ef95af139f0bee03a28bc7e484cce8b71daff9b5  Veil-Windows-arm64.exe",
].join("\n") + "\n";

const releases: Record<string, Release> = {
  "Veil-android.apk": {
    key: "downloads/Veil-android.apk",
    size: 86055742,
    sha256: "a1c74dbe65f778319e90c6749a9e2cb8a9f73aebdb9d8bdac31d8d8702869a1a",
    type: "application/vnd.android.package-archive",
    filename: "Veil-android.apk",
    cacheControl: "public, max-age=31536000, immutable",
  },
  "Veil-iOS.ipa": {
    key: "downloads/Veil-iOS.ipa",
    size: 10552764,
    sha256: "f8d0cfbd38800d6ebded35a016bbfa15b10005f57447c90e3eb8cbe9b9fdcf26",
    type: "application/octet-stream",
    filename: "Veil-iOS.ipa",
    cacheControl: "public, max-age=31536000, immutable",
  },
  "Veil-macOS-arm64.dmg": {
    key: "downloads/Veil-macOS-arm64.dmg",
    size: 19523892,
    sha256: "e92587d7e3a6a71d7722ea7c64ab809c2ba7626a1930335112494a77f2b7495c",
    type: "application/x-apple-diskimage",
    filename: "Veil-macOS-arm64.dmg",
    cacheControl: "public, max-age=31536000, immutable",
  },
  "Veil-macOS-x64.dmg": {
    key: "downloads/Veil-macOS-x64.dmg",
    size: 19770730,
    sha256: "6e79837159834ec1a3da5e69383c48c9fced4a5714c9735b401eb68e8d437782",
    type: "application/x-apple-diskimage",
    filename: "Veil-macOS-x64.dmg",
    cacheControl: "public, max-age=31536000, immutable",
  },
  "Veil-Windows-x64.exe": {
    key: "downloads/Veil-Windows-x64.exe",
    size: 53608912,
    sha256: "0a0f63e2abad53b3629e2b63210a0e4cbcb82e20bd62611f6d819dd766a28fbc",
    type: "application/vnd.microsoft.portable-executable",
    filename: "Veil-Windows-x64.exe",
    cacheControl: "public, max-age=31536000, immutable",
  },
  "Veil-Windows-arm64.exe": {
    key: "downloads/Veil-Windows-arm64.exe",
    size: 48032715,
    sha256: "ff42c49d5cd084da882a2726ef95af139f0bee03a28bc7e484cce8b71daff9b5",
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
    const { name } = req.params as { name: string };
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
    const local = storagePath(release.key);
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