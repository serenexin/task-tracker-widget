// Bearer keys: random, shown once, stored as SHA-256, never expire, revocable.
// The key decides the actor written to the activity log.
import type { Sql } from "./db.ts";
import { HttpError } from "./http.ts";

export type Actor = "owner" | "agent";

export interface KeyContext {
  keyId: number;
  actor: Actor;
}

export function generateKey(): string {
  const bytes = crypto.getRandomValues(new Uint8Array(32));
  const b64 = btoa(String.fromCharCode(...bytes)).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
  return `tw_${b64}`;
}

export async function hashKey(key: string): Promise<string> {
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(key));
  return Array.from(new Uint8Array(digest), (b) => b.toString(16).padStart(2, "0")).join("");
}

export async function createKey(sql: Sql, name: string, actor: Actor): Promise<{ id: number; key: string }> {
  const key = generateKey();
  const [row] = await sql`
    insert into api_keys (name, actor, key_hash) values (${name}, ${actor}, ${await hashKey(key)})
    returning id`;
  return { id: row.id as number, key };
}

export async function authenticate(sql: Sql, req: Request): Promise<KeyContext> {
  const header = req.headers.get("authorization") ?? "";
  const m = /^Bearer\s+(\S+)$/i.exec(header);
  if (!m || !m[1].startsWith("tw_") || m[1].length > 200) {
    throw new HttpError(401, "unauthorized", "Send Authorization: Bearer <key>.");
  }
  const [row] = await sql`
    select id, actor from api_keys where key_hash = ${await hashKey(m[1])} and revoked_at is null`;
  if (!row) throw new HttpError(401, "unauthorized", "Key not recognised or revoked.");
  await sql`
    update api_keys set last_used_at = now()
    where id = ${row.id} and (last_used_at is null or last_used_at < now() - interval '1 minute')`;
  return { keyId: row.id as number, actor: row.actor as Actor };
}

export async function rateLimit(sql: Sql, keyId: number, perMinute: number): Promise<void> {
  const [row] = await sql`
    insert into rate_counters (key_id, window_start, count)
    values (${keyId}, date_trunc('minute', now()), 1)
    on conflict (key_id, window_start) do update set count = rate_counters.count + 1
    returning count`;
  if (Math.random() < 0.02) await sql`delete from rate_counters where window_start < now() - interval '1 hour'`;
  if ((row.count as number) > perMinute) {
    throw new HttpError(429, "rate_limited", `More than ${perMinute} requests this minute. Wait and retry.`);
  }
}
