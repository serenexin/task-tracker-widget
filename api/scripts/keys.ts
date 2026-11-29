// Key admin. The key is printed ONCE to stdout so it can be piped straight into its home
// (the Mac app's Keychain import, or a chmod 600 file); it is never stored in plain text here.
//   deno task keys create <name> <owner|agent>
//   deno task keys list
//   deno task keys revoke <id>
import { connect, databaseUrlFromEnv } from "../src/db.ts";
import { createKey } from "../src/auth.ts";

const sql = connect(databaseUrlFromEnv());
const [cmd, a, b] = Deno.args;
if (cmd === "create" && a && (b === "owner" || b === "agent")) {
  const { id, key } = await createKey(sql, a, b);
  console.error(`created key id=${id} name=${a} actor=${b}`);
  console.log(key);
} else if (cmd === "list") {
  const rows = await sql`select id, name, actor, created_at, revoked_at, last_used_at from api_keys order by id`;
  for (const r of rows) console.log(JSON.stringify(r));
} else if (cmd === "revoke" && /^\d+$/.test(a ?? "")) {
  const r = await sql`update api_keys set revoked_at = now() where id = ${Number(a)} and revoked_at is null returning id`;
  console.log(r.length ? `revoked ${a}` : `no active key ${a}`);
} else {
  console.error("usage: keys create <name> <owner|agent> | keys list | keys revoke <id>");
  Deno.exitCode = 2;
}
await sql.end();
