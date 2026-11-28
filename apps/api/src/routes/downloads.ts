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
  "869ba28eef15231ef666ff8b6f0cf5b82795e06de0bbde694a31b1a8d9a3fda6  Veil-android.apk",
  "b2259fbf06d61fe50503d116c3494b262c98afc5bcd5516238556147cea4c609  Veil-iOS.ipa",
  "86ca3b3824a46d04539fddf7ba5cf625ba46c4821ae05ce93945e2682d8082ec  Veil-macOS-arm64.dmg",
  "3caec8f37b22e5d0f655055175e7b9de80626a8f88950cd11f0236a86329d983  Veil-macOS-x64.dmg",
  "2afc2b3e36534c6f739f7f172c1e92bfe93f3858ae437ef91933b54b1e7cbcac  Veil-Windows-x64.exe",
  "4c0d98b54f53994e122a13e25e655cd7fa41f440c029ef2ec375c25bf8354bcf  Veil-Windows-arm64.exe",
].join("\n") + "\n";

const releases: Record<string, Release> = {
  "Veil-android.apk": {
    key: "downloads/Veil-android.apk",
    size: 86219928,
    sha256: "869ba28eef15231ef666ff8b6f0cf5b82795e06de0bbde694a31b1a8d9a3fda6",
    type: "application/vnd.android.package-archive",
    filename: "Veil-android.apk",
    cacheControl: "public, max-age=31536000, immutable",
  },
  "Veil-iOS.ipa": {
    key: "downloads/Veil-iOS.ipa",
    size: 10643697,
    sha256: "b2259fbf06d61fe50503d116c3494b262c98afc5bcd5516238556147cea4c609",
    type: "application/octet-stream",
    filename: "Veil-iOS.ipa",
    cacheControl: "public, max-age=31536000, immutable",
  },
  "Veil-macOS-arm64.dmg": {
    key: "downloads/Veil-macOS-arm64.dmg",
    size: 19621662,
    sha256: "86ca3b3824a46d04539fddf7ba5cf625ba46c4821ae05ce93945e2682d8082ec",
    type: "application/x-apple-diskimage",
    filename: "Veil-macOS-arm64.dmg",
    cacheControl: "public, max-age=31536000, immutable",
  },
  "Veil-macOS-x64.dmg": {
    key: "downloads/Veil-macOS-x64.dmg",
    size: 19879182,
    sha256: "3caec8f37b22e5d0f655055175e7b9de80626a8f88950cd11f0236a86329d983",
    type: "application/x-apple-diskimage",
    filename: "Veil-macOS-x64.dmg",
    cacheControl: "public, max-age=31536000, immutable",
  },
  "Veil-Windows-x64.exe": {
    key: "downloads/Veil-Windows-x64.exe",
    size: 53639565,
    sha256: "2afc2b3e36534c6f739f7f172c1e92bfe93f3858ae437ef91933b54b1e7cbcac",
    type: "application/vnd.microsoft.portable-executable",
    filename: "Veil-Windows-x64.exe",
    cacheControl: "public, max-age=31536000, immutable",
  },
  "Veil-Windows-arm64.exe": {
    key: "downloads/Veil-Windows-arm64.exe",
    size: 48063763,
    sha256: "4c0d98b54f53994e122a13e25e655cd7fa41f440c029ef2ec375c25bf8354bcf",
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