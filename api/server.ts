// Local server: the same handler the cloud runs, bound to this Mac only.
import { connect, databaseUrlFromEnv } from "./src/db.ts";
import { createApp } from "./src/app.ts";

const port = Number(Deno.env.get("PORT") ?? 8787);
const app = createApp({ sql: connect(databaseUrlFromEnv()), tz: Deno.env.get("TW_TIMEZONE") ?? undefined });
Deno.serve({ hostname: "127.0.0.1", port, onListen: () => console.log(`task widget api on http://127.0.0.1:${port}`) }, app);
