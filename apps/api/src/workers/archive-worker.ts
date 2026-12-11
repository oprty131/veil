import { config, telegramEnabled, telegramGatewayEnabled } from "../config.js";
import { runArchiveCycle } from "../services/archive.js";

export type WorkerHandle = { stop(): void };

/**
 * Periodically moves cold messages to Telegram and frees their Postgres payload.
 * A Postgres advisory lock makes this safe across multiple API instances.
 */
export function startArchiveWorker(): WorkerHandle {
  if (!telegramEnabled() && !telegramGatewayEnabled()) {
    console.log("[archive] Telegram not configured - cold storage worker idle");
    return { stop() {} };
  }
  let running = false;
  const tick = async () => {
    if (running) return;
    running = true;
    try {
      const result = await runArchiveCycle();
      if (result.messages > 0) {
        console.log(
          "[archive] moved " + result.messages + " messages (" + result.bytes + " bytes) from " + result.conversations + " chats",
        );
      }
    } catch (err) {
      console.error("[archive] cycle failed", (err as Error).message);
    } finally {
      running = false;
    }
  };
  const timer = setInterval(() => void tick(), config.archive.cronMs);
  timer.unref?.();
  void tick();
  console.log("[archive] worker started (every " + Math.round(config.archive.cronMs / 1000) + "s)");
  return { stop: () => clearInterval(timer) };
}
