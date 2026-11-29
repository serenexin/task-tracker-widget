// The whole API as one fetch handler: auth → rate limit → idempotency → route.
// Runs under Deno.serve locally and as a Neon Function (Node) in the cloud.
import type { Sql } from "./db.ts";
import type { Ctx } from "./ctx.ts";
import { authenticate, hashKey, rateLimit } from "./auth.ts";
import { asObject, errorResponse, HttpError, json, parseId, readJson } from "./http.ts";
import { DEFAULT_TZ, localNow } from "./time.ts";
import * as tasks from "./tasks.ts";
import * as projects from "./projects.ts";
import * as focus from "./focus.ts";
import { listActivity, undoActivity } from "./activity.ts";
import { stats } from "./stats.ts";
import type { Row } from "./model.ts";

export interface AppOptions {
  sql: Sql;
  tz?: string;
  clock?: () => Date;
  ratePerMinute?: number;
  log?: (line: string) => void;
}

type Handler = (ctx: Ctx, m: string[], req: Request, url: URL) => Promise<Row>;

const body = async (req: Request) => asObject(await readJson(req));

const ROUTES: Array<[string, RegExp, Handler]> = [
  ["GET", /^\/sync$/, async (ctx) => {
    await tasks.purgeTrash(ctx.sql); // cheap (partial index); runs on every sync so the 30 days hold
    const [r] = await ctx.sql`select coalesce(max(id), 0)::int as rev from activity_log`;
    return { rev: r.rev, date: ctx.now.date };
  }],
  ["GET", /^\/today$/, (ctx) => tasks.today(ctx)],
  ["PUT", /^\/today$/, async (ctx, _m, req) => tasks.planToday(ctx, await body(req))],
  ["GET", /^\/tasks$/, (ctx, _m, _r, url) => tasks.listTasks(ctx, url.searchParams)],
  ["POST", /^\/tasks$/, async (ctx, _m, req) => tasks.createTasks(ctx, await readJson(req))],
  ["GET", /^\/tasks\/([^/]+)$/, (ctx, m) => tasks.getTask(ctx, parseId(m[1]))],
  ["PATCH", /^\/tasks\/([^/]+)$/, async (ctx, m, req) => tasks.updateTask(ctx, parseId(m[1]), await body(req))],
  ["DELETE", /^\/tasks\/([^/]+)$/, (ctx, m) => tasks.deleteTask(ctx, parseId(m[1]))],
  ["POST", /^\/tasks\/([^/]+)\/complete$/, (ctx, m) => tasks.completeTask(ctx, parseId(m[1]))],
  ["POST", /^\/tasks\/([^/]+)\/reopen$/, (ctx, m) => tasks.reopenTask(ctx, parseId(m[1]))],
  ["POST", /^\/tasks\/([^/]+)\/restore$/, (ctx, m) => tasks.restoreTask(ctx, parseId(m[1]))],
  ["POST", /^\/tasks\/([^/]+)\/focus\/start$/, (ctx, m) => focus.startFocus(ctx, parseId(m[1]))],
  ["POST", /^\/tasks\/([^/]+)\/focus\/stop$/, (ctx, m) => focus.stopFocus(ctx, parseId(m[1]))],
  ["GET", /^\/focus$/, (ctx) => focus.currentFocus(ctx)],
  ["GET", /^\/projects$/, (ctx, _m, _r, url) => projects.listProjects(ctx, url.searchParams)],
  ["POST", /^\/projects$/, async (ctx, _m, req) => projects.createProject(ctx, await body(req))],
  ["PATCH", /^\/projects\/([^/]+)$/, async (ctx, m, req) => projects.updateProject(ctx, parseId(m[1]), await body(req))],
  ["DELETE", /^\/projects\/([^/]+)$/, (ctx, m) => projects.archiveProject(ctx, parseId(m[1]))],
  ["GET", /^\/activity$/, (ctx, _m, _r, url) => listActivity(ctx, url.searchParams)],
  ["POST", /^\/activity\/([^/]+)\/undo$/, (ctx, m) => undoActivity(ctx, parseId(m[1]))],
  ["GET", /^\/stats$/, (ctx, _m, _r, url) => stats(ctx, url.searchParams)],
];

/** Strip an optional /api prefix so local and cloud paths are identical. */
export function routePath(pathname: string): string {
  const p = pathname.replace(/^\/api(?=\/|$)/, "");
  return (p.replace(/\/+$/, "") || "/");
}

async function dispatch(ctx: Ctx, req: Request, url: URL, path: string): Promise<Response> {
  let methodMismatch = false;
  for (const [method, re, handler] of ROUTES) {
    const m = re.exec(path);
    if (!m) continue;
    if (method !== req.method) {
      methodMismatch = true;
      continue;
    }
    return json(await handler(ctx, m, req, url));
  }
  if (methodMismatch) throw new HttpError(405, "method_not_allowed", `${req.method} is not allowed on ${path}.`);
  throw new HttpError(404, "not_found", `No route ${req.method} ${path}.`);
}

/** Lets handlers written as `ctx.sql.begin(...)` run inside an outer transaction (as a savepoint). */
function inTransaction(tx: Sql): Sql {
  return new Proxy(tx, {
    get(target, prop, receiver) {
      if (prop === "begin") return (fn: (t: Sql) => unknown) => target.savepoint((t: Sql) => fn(inTransaction(t)));
      return Reflect.get(target, prop, receiver);
    },
  });
}

/**
 * A write with an Idempotency-Key runs in ONE transaction together with its idempotency record:
 * the change and the stored response commit together or not at all, so a crash can never leave
 * a done change without its record. A second identical request blocks on the record's primary key
 * until the first commits, then replays the stored response; if the first rolled back, it runs.
 */
async function withIdempotency(
  sql: Sql, keyId: number, req: Request, path: string, run: (db: Sql) => Promise<Response>,
): Promise<Response> {
  const idem = req.headers.get("idempotency-key");
  if (!idem || req.method === "GET") return run(sql);
  if (idem.length > 200) throw new HttpError(400, "bad_idempotency_key", "Idempotency-Key is longer than 200 characters.");
  const bodyHash = await hashKey(await req.clone().text());
  const out = await sql.begin(async (tx: Sql) => {
    const claimed = await tx`
      insert into idempotency_keys (key_id, idem_key, method, path, body_hash)
      values (${keyId}, ${idem}, ${req.method}, ${path}, ${bodyHash})
      on conflict do nothing returning idem_key`;
    if (!claimed.length) {
      const [prev] = await tx`select * from idempotency_keys where key_id = ${keyId} and idem_key = ${idem}`;
      if (prev.method !== req.method || prev.path !== path || prev.body_hash !== bodyHash) {
        throw new HttpError(422, "idempotency_key_reused", "This Idempotency-Key was already used for a different request.");
      }
      if (prev.status === null) {
        // Only possible for a record left by a build before the atomic version: the change may or
        // may not have landed, so neither replay nor run it again.
        throw new HttpError(409, "indeterminate", "This Idempotency-Key has an unfinished old record. Use a new key after checking the task.");
      }
      return { status: prev.status as number, body: prev.body, replay: true };
    }
    const res = await run(inTransaction(tx));
    const body = JSON.parse(await res.text());
    await tx`update idempotency_keys set status = ${res.status}, body = ${tx.json(body)}
             where key_id = ${keyId} and idem_key = ${idem}`;
    return { status: res.status, body, replay: false };
  });
  if (Math.random() < 0.02) await sql`delete from idempotency_keys where created_at < now() - interval '7 days'`;
  return json(out.body, out.status, out.replay ? { "idempotent-replay": "true" } : {});
}

export function createApp(opts: AppOptions): (req: Request) => Promise<Response> {
  const { sql } = opts;
  const tz = opts.tz ?? DEFAULT_TZ;
  const clock = opts.clock ?? (() => new Date());
  const ratePerMinute = opts.ratePerMinute ?? 300;
  const log = opts.log ?? ((line: string) => console.log(line));

  return async (req: Request): Promise<Response> => {
    const url = new URL(req.url);
    const path = routePath(url.pathname);
    const started = Date.now();
    let res: Response;
    try {
      // Auth comes first on every path, including unknown ones: no key, no information.
      const key = await authenticate(sql, req);
      await rateLimit(sql, key.keyId, ratePerMinute);
      const ctx: Ctx = { sql, actor: key.actor, now: localNow(clock(), tz), tz };
      res = await withIdempotency(sql, key.keyId, req, path, (db) => dispatch({ ...ctx, sql: db }, req, url, path));
    } catch (e) {
      if (e instanceof HttpError) res = errorResponse(e);
      else {
        // The kind of error and the database's error code only: a message can quote the query or the values in it.
        const err = e as { name?: unknown; code?: unknown };
        const kind = [err?.name, err?.code].filter((x) => typeof x === "string" && /^[A-Za-z0-9_]{1,40}$/.test(x)).join(" ");
        log(`error ${req.method} ${path}: ${kind || "unknown"}`);
        res = errorResponse(new HttpError(500, "server_error", "Something went wrong. Safe to retry with the same Idempotency-Key."));
      }
    }
    // Only method, path and status: never headers, query strings or bodies.
    log(`${req.method} ${path} ${res.status} ${Date.now() - started}ms`);
    return res;
  };
}
