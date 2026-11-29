// What every route handler gets: the database, who is calling, and the local clock.
import type { Sql } from "./db.ts";
import type { Actor } from "./auth.ts";
import type { LocalNow } from "./time.ts";

export interface Ctx {
  sql: Sql;
  actor: Actor;
  now: LocalNow;
  tz: string;
}
