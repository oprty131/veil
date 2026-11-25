import { GetObjectCommand, PutObjectCommand, S3Client } from "@aws-sdk/client-s3";
import type { Readable } from "node:stream";
import { config, b2Enabled } from "../config.js";

let client: S3Client | null = null;

export function b2ObjectKey(storageKey: string): string {
  const prefix = config.b2.prefix.replace(/^\/+|\/+$/g, "");
  return prefix ? prefix + "/" + storageKey.replace(/^\/+/, "") : storageKey;
}

function s3(): S3Client {
  if (!b2Enabled()) throw new Error("Backblaze B2 is not configured");
  if (!client) {
    client = new S3Client({
      endpoint: config.b2.endpoint,
      region: config.b2.region,
      forcePathStyle: true,
      credentials: {
        accessKeyId: config.b2.keyId,
        secretAccessKey: config.b2.applicationKey,
      },
      // B2 accepts the standard SigV4 request, but not every optional AWS
      // checksum extension. Keeping checksums at "when required" avoids
      // uploads being rejected by older B2 regions.
      requestChecksumCalculation: "WHEN_REQUIRED",
      responseChecksumValidation: "WHEN_REQUIRED",
    });
  }
  return client;
}

export async function b2Put(
  storageKey: string,
  body: Readable,
  contentType: string,
  contentLength: number,
): Promise<void> {
  await s3().send(
    new PutObjectCommand({
      Bucket: config.b2.bucket,
      Key: b2ObjectKey(storageKey),
      Body: body,
      ContentType: contentType,
      ContentLength: contentLength,
    }),
  );
}

export async function b2Get(storageKey: string): Promise<{
  body: Readable;
  contentLength?: number;
  contentType?: string;
}> {
  const result = await s3().send(
    new GetObjectCommand({ Bucket: config.b2.bucket, Key: b2ObjectKey(storageKey) }),
  );
  if (!result.Body) throw new Error("B2 returned an empty object");
  return {
    body: result.Body as Readable,
    contentLength: result.ContentLength,
    contentType: result.ContentType,
  };
}

export async function b2Delete(storageKey: string): Promise<void> {
  // Imported lazily so the delete path stays optional for older deployments.
  const { DeleteObjectCommand } = await import("@aws-sdk/client-s3");
  await s3().send(new DeleteObjectCommand({ Bucket: config.b2.bucket, Key: b2ObjectKey(storageKey) }));
}
