// Neon Function entry: the same API handler the local Deno server runs, on Node 24.
// Neon injects DATABASE_URL (the pooled connection to this branch's database).
import { connect, env } from "../api/src/db.ts";
import { createApp } from "../api/src/app.ts";

const app = createApp({ sql: connect(env("DATABASE_URL")), tz: env("TW_TIMEZONE") ?? "UTC" });

export default { fetch: (request: Request) => app(request) };
