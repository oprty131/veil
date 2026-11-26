import type { FastifyInstance, FastifyReply } from "fastify";
import { b2Enabled } from "../config.js";
import { notFound, unavailable } from "../errors.js";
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
  "492e7590a87f625ea6abc3cf9b64628aa8d206a45f5eb011ad3418e12a389011  Veil-android.apk",
  "2ccfecfacb578bb1a95696ddfe212c3e34604bcf2f4570da0c3f235c93a33d2a  Veil-Windows.zip",
  "8ecc148c23d8913a4c7d3bc218b17dca97d6d536edef1e6740d53fe5c8b9b811  Veil-iOS.ipa",
  "365fc991fd4861772618ddc5ac5a7898b52b0c789a1b0313efce4c23b5a1a01b  Veil-macOS.zip",
].join("\n") + "\n";

const releases: Record<string, Release> = {
  "Veil-android.apk": {
    key: "downloads/Veil-android.apk",
    size: 65_128_528,
    sha256: "492e7590a87f625ea6abc3cf9b64628aa8d206a45f5eb011ad3418e12a389011",
    type: "application/vnd.android.package-archive",
    filename: "Veil-android.apk",
    cacheControl: "public, max-age=31536000, immutable",
  },
  "Veil-Windows.zip": {
    key: "downloads/Veil-Windows.zip",
    size: 73_915_284,
    sha256: "2ccfecfacb578bb1a95696ddfe212c3e34604bcf2f4570da0c3f235c93a33d2a",
    type: "application/zip",
    filename: "Veil-Windows.zip",
    cacheControl: "public, max-age=31536000, immutable",
  },
  "Veil-iOS.ipa": {
    key: "downloads/Veil-iOS.ipa",
    size: 10_748_791,
    sha256: "8ecc148c23d8913a4c7d3bc218b17dca97d6d536edef1e6740d53fe5c8b9b811",
    type: "application/octet-stream",
    filename: "Veil-iOS.ipa",
    cacheControl: "public, max-age=31536000, immutable",
  },
  "Veil-macOS.zip": {
    key: "downloads/Veil-macOS.zip",
    size: 21_554_607,
    sha256: "365fc991fd4861772618ddc5ac5a7898b52b0c789a1b0313efce4c23b5a1a01b",
    type: "application/zip",
    filename: "Veil-macOS.zip",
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
    if (!release.key || !b2Enabled()) throw unavailable("Download storage is not configured");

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