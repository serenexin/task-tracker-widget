// Applies db/migrations/*.sql in order, once each.
import { connect, databaseUrlFromEnv } from "../src/db.ts";

const sql = connect(databaseUrlFromEnv());
const dir = new URL("../../db/migrations/", import.meta.url);
await sql`create table if not exists schema_migrations (name text primary key, applied_at timestamptz not null default now())`;
await sql`alter table schema_migrations enable row level security`;
const files = [...Deno.readDirSync(dir)].map((e) => e.name).filter((n) => n.endsWith(".sql")).sort();
for (const name of files) {
  const [done] = await sql`select 1 from schema_migrations where name = ${name}`;
  if (done) continue;
  const text = await Deno.readTextFile(new URL(name, dir));
  await sql.begin(async (tx: typeof sql) => {
    await tx.unsafe(text);
    await tx`insert into schema_migrations (name) values (${name})`;
  });
  console.log(`applied ${name}`);
}
await sql.end();
