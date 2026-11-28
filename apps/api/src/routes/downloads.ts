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
  "841e182da11e4cf02e32412b9ac0b12520f6972bcd9309697d894de9abdeaaf0  Veil-android.apk",
  "de1075a3949ab6c4375ff0ef08363b1a0510021841ef863ffc6d0a754d855e32  Veil-iOS.ipa",
  "faf1371355d356be173e67f7f51268532d595b98d2014673a9056b9f8bafafb1  Veil-macOS-arm64.dmg",
  "2644b92d96744c65ff56dbf2f03881a37d2bb3c0a7189304314d9d1011ae27af  Veil-macOS-x64.dmg",
  "748b6f92042a63690e794a800bd1235a65dbb75c0bc47800130e32ca94ab574f  Veil-Windows-x64.exe",
  "d51b03442d7c91e38259cd205c5e391d4a3aa1c28b1eccac3357c0810c9b5e4b  Veil-Windows-arm64.exe",
].join("\n") + "\n";

const releases: Record<string, Release> = {
  "Veil-android.apk": {
    key: "downloads/Veil-android.apk",
    size: 86293392,
    sha256: "841e182da11e4cf02e32412b9ac0b12520f6972bcd9309697d894de9abdeaaf0",
    type: "application/vnd.android.package-archive",
    filename: "Veil-android.apk",
    cacheControl: "public, max-age=31536000, immutable",
  },
  "Veil-iOS.ipa": {
    key: "downloads/Veil-iOS.ipa",
    size: 10673052,
    sha256: "de1075a3949ab6c4375ff0ef08363b1a0510021841ef863ffc6d0a754d855e32",
    type: "application/octet-stream",
    filename: "Veil-iOS.ipa",
    cacheControl: "public, max-age=31536000, immutable",
  },
  "Veil-macOS-arm64.dmg": {
    key: "downloads/Veil-macOS-arm64.dmg",
    size: 19645908,
    sha256: "faf1371355d356be173e67f7f51268532d595b98d2014673a9056b9f8bafafb1",
    type: "application/x-apple-diskimage",
    filename: "Veil-macOS-arm64.dmg",
    cacheControl: "public, max-age=31536000, immutable",
  },
  "Veil-macOS-x64.dmg": {
    key: "downloads/Veil-macOS-x64.dmg",
    size: 19906116,
    sha256: "2644b92d96744c65ff56dbf2f03881a37d2bb3c0a7189304314d9d1011ae27af",
    type: "application/x-apple-diskimage",
    filename: "Veil-macOS-x64.dmg",
    cacheControl: "public, max-age=31536000, immutable",
  },
  "Veil-Windows-x64.exe": {
    key: "downloads/Veil-Windows-x64.exe",
    size: 53638432,
    sha256: "748b6f92042a63690e794a800bd1235a65dbb75c0bc47800130e32ca94ab574f",
    type: "application/vnd.microsoft.portable-executable",
    filename: "Veil-Windows-x64.exe",
    cacheControl: "public, max-age=31536000, immutable",
  },
  "Veil-Windows-arm64.exe": {
    key: "downloads/Veil-Windows-arm64.exe",
    size: 48064333,
    sha256: "d51b03442d7c91e38259cd205c5e391d4a3aa1c28b1eccac3357c0810c9b5e4b",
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