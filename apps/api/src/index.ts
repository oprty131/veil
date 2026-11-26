import { buildServer } from "./server.js";
import { config, assertProductionSecrets } from "./config.js";
import { closeDb } from "./db/index.js";
import { migrate } from "./db/migrate.js";
import { startArchiveWorker } from "./workers/archive-worker.js";

async function main(): Promise<void> {
  assertProductionSecrets();
  if (process.env.MIGRATE_ON_START !== "false") {
    const applied = await migrate();
    if (applied.length) console.log("[db] applied migrations: " + applied.join(", "));
  }
  const { app, hub } = await buildServer();
  const worker = startArchiveWorker();
  await app.listen({ port: config.port, host: config.host });
  console.log("[api] listening on " + config.publicUrl + " (port " + config.port + ")");

  const shutdown = async (signal: string) => {
    console.log("[api] " + signal + " received, shutting down");
    worker.stop();
    await app.close().catch(() => undefined);
    hub.close();
    await closeDb().catch(() => undefined);
    process.exit(0);
  };
  process.on("SIGINT", () => void shutdown("SIGINT"));
  process.on("SIGTERM", () => void shutdown("SIGTERM"));
}

process.on("unhandledRejection", (reason) => {
  // A single failed background promise (telegram mirror, cache publish, …)
  // must not take the whole API down and turn every request into a proxy 502.
  console.error("[api] unhandled rejection", reason);
});

main().catch(async (err) => {
  console.error("[api] fatal", err);
  await closeDb().catch(() => undefined);
  process.exit(1);
});
