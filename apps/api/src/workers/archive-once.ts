import { config } from "../config.js";
import { closeDb } from "../db/index.js";
import { runArchiveCycle } from "../services/archive.js";
import { createCache } from "../cache.js";
import { setArchiveCache } from "../services/archive.js";

const cache = await createCache();
setArchiveCache(cache);
const result = await runArchiveCycle();
console.log(JSON.stringify({ archiveAfterDays: config.archive.afterDays, ...result }, null, 2));
await cache.close();
await closeDb();
