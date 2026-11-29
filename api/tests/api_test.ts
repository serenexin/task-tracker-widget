// API tests against the local test database (PGDATABASE=task_widget_test). Wipes it first.
import { assert, assertEquals } from "@std/assert";
import { connect } from "../src/db.ts";
import { createApp } from "../src/app.ts";
import { createKey } from "../src/auth.ts";
import { addDays, localNow } from "../src/time.ts";

if (Deno.env.get("PGDATABASE") !== "task_widget_test") {
  throw new Error("Tests wipe the database: run with PGDATABASE=task_widget_test.");
}

const sql = connect();
// The postgres pool keeps idle-connection timers across tests; they are not leaks of the code under test.
const test = (name: string, fn: () => Promise<void>) => Deno.test({ name, fn, sanitizeOps: false, sanitizeResources: false });
// The test clock is 10:00 in a UTC+8 zone (so "today" is not always the UTC date) on the real today, so rows the database stamps with now()
// (completed_at, focus started_at) fall on the same day the API thinks it is.
const TODAY = localNow(new Date(), "Asia/Singapore").date;
const TOMORROW = addDays(TODAY, 1), YESTERDAY = addDays(TODAY, -1);
const at = (utcTime: string) => new Date(`${TODAY}T${utcTime}Z`); // UTC+8: 02:00Z is 10:00 local
let clockNow = at("02:00:00");
const app = createApp({ sql, tz: "Asia/Singapore", clock: () => clockNow, ratePerMinute: 10_000, log: () => {} });

await sql`truncate idempotency_keys, rate_counters, activity_log, focus_sessions, tasks, projects, api_keys restart identity cascade`;
const panelKey = (await createKey(sql, "panel", "owner")).key;
const agentKey = (await createKey(sql, "agent", "agent")).key;

async function call(method: string, path: string, opts: { key?: string | null; body?: unknown; headers?: Record<string, string> } = {}) {
  const headers: Record<string, string> = { ...(opts.headers ?? {}) };
  const key = opts.key === undefined ? panelKey : opts.key;
  if (key) headers.authorization = `Bearer ${key}`;
  if (opts.body !== undefined) headers["content-type"] = "application/json";
  const res = await app(new Request(`http://local${path}`, {
    method,
    headers,
    body: opts.body === undefined ? undefined : JSON.stringify(opts.body),
  }));
  const text = await res.text();
  return { status: res.status, body: text ? JSON.parse(text) : null, headers: res.headers };
}

const ROUTES: Array<[string, string]> = [
  ["GET", "/sync"], ["GET", "/today"], ["PUT", "/today"], ["GET", "/tasks"], ["POST", "/tasks"],
  ["GET", "/tasks/1"], ["PATCH", "/tasks/1"], ["DELETE", "/tasks/1"], ["POST", "/tasks/1/complete"],
  ["POST", "/tasks/1/reopen"], ["POST", "/tasks/1/restore"], ["POST", "/tasks/1/focus/start"],
  ["POST", "/tasks/1/focus/stop"], ["GET", "/focus"], ["GET", "/projects"], ["POST", "/projects"],
  ["PATCH", "/projects/1"], ["DELETE", "/projects/1"], ["GET", "/activity"], ["POST", "/activity/1/undo"],
  ["GET", "/stats"], ["GET", "/no-such-route"],
];

test("every route: no key → 401, random key → 401", async () => {
  const random = "tw_" + "A".repeat(43);
  for (const [m, p] of ROUTES) {
    assertEquals((await call(m, p, { key: null })).status, 401, `${m} ${p} without key`);
    assertEquals((await call(m, p, { key: random })).status, 401, `${m} ${p} random key`);
    assertEquals((await call(m, p, { key: "not-a-key" })).status, 401, `${m} ${p} junk`);
  }
});

test("revoked key → 401", async () => {
  const { id, key } = await createKey(sql, "old", "agent");
  assertEquals((await call("GET", "/today", { key })).status, 200);
  await sql`update api_keys set revoked_at = now() where id = ${id}`;
  assertEquals((await call("GET", "/today", { key })).status, 401);
});

test("an /api prefix routes the same", async () => {
  assertEquals((await call("GET", "/api/today")).status, 200);
});

test("create with only a title; edit every field", async () => {
  const c = await call("POST", "/tasks", { body: { title: "  Reply supplier  " } });
  assertEquals(c.status, 200);
  assertEquals(c.body.task.title, "Reply supplier");
  assertEquals(c.body.task.quadrant, "later");
  assertEquals(c.body.task.by_agent, false);
  const p = await call("POST", "/projects", { body: { name: "Website" } });
  const id = c.body.task.id;
  const e = await call("PATCH", `/tasks/${id}`, {
    body: {
      title: "Reply supplier", notes: "about MOQ", project_id: p.body.project.id, urgent: true, important: true,
      due_date: TOMORROW, due_time: "17:00", today_date: "today", today_sort: 2, question: "Which email?", answer: null,
    },
  });
  assertEquals(e.status, 200);
  const t = e.body.task;
  assertEquals([t.title, t.notes, t.project_id, t.quadrant, t.due_date, t.due_time, t.today_date, t.today_sort],
    ["Reply supplier", "about MOQ", p.body.project.id, "urgent_important", TOMORROW, "17:00", TODAY, 2]);
  assertEquals(t.needs_answer, true);
  const a = await call("PATCH", `/tasks/${id}`, { body: { answer: "the Nov 12 one" } });
  assertEquals(a.body.task.needs_answer, false);
});

test("validation is explicit", async () => {
  assertEquals((await call("POST", "/tasks", { body: {} })).body.error, "invalid_field");
  assertEquals((await call("POST", "/tasks", { body: { title: "x", colour: "red" } })).body.error, "unknown_field");
  assertEquals((await call("POST", "/tasks", { body: { title: "x", due_date: "2026-02-30" } })).body.error, "invalid_field");
  assertEquals((await call("POST", "/tasks", { body: { title: "x", due_time: "17:00" } })).body.error, "invalid_field");
  assertEquals((await call("POST", "/tasks", { body: { title: "x", project_id: 99999 } })).status, 400);
  assertEquals((await call("PATCH", "/tasks/abc", { body: { title: "x" } })).status, 404);
});

test("agent adds → panel sees 🤖 on today within one fetch", async () => {
  const c = await call("POST", "/tasks", { key: agentKey, body: { title: "Book flight", today_date: "today", quadrant: "important" } });
  assertEquals(c.body.task.by_agent, true);
  assertEquals(c.body.task.created_by, "agent");
  const today = await call("GET", "/today");
  assertEquals(today.body.timezone, "Asia/Singapore"); // the panel formats its dates in the zone the API reports
  const t = today.body.tasks.find((x: { id: number }) => x.id === c.body.task.id);
  assert(t, "task is on today");
  assertEquals(t.by_agent, true);
});

test("batch create", async () => {
  const r = await call("POST", "/tasks", { key: agentKey, body: { tasks: [{ title: "a" }, { title: "b", urgent: true }] } });
  assertEquals(r.body.count, 2);
  const bad = await call("POST", "/tasks", { key: agentKey, body: [{ title: "ok" }, { title: "" }] });
  assertEquals(bad.status, 400);
  assert(bad.body.message.startsWith("Item 1"));
});

test("today order: overdue → 🔴 → 🟡 → 🔵 → ⚪, then today_sort; done listed apart", async () => {
  await sql`update tasks set today_date = null`;
  const mk = async (body: Record<string, unknown>) => (await call("POST", "/tasks", { body: { today_date: "today", ...body } })).body.task.id;
  const later = await mk({ title: "later" });
  const urgent = await mk({ title: "urgent", urgent: true });
  const imp2 = await mk({ title: "important 2", important: true, today_sort: 2 });
  const imp1 = await mk({ title: "important 1", important: true, today_sort: 1 });
  const ui = await mk({ title: "urgent important", urgent: true, important: true });
  const overdue = (await call("POST", "/tasks", { body: { title: "overdue", due_date: YESTERDAY } })).body.task.id;
  const lateToday = (await call("POST", "/tasks", { body: { title: "9am today", due_date: "today", due_time: "09:00" } })).body.task.id;
  const notToday = (await call("POST", "/tasks", { body: { title: "someday" } })).body.task.id;
  const doneId = await mk({ title: "done one" });
  await call("POST", `/tasks/${doneId}/complete`);
  const r = await call("GET", "/today");
  const ids = r.body.tasks.map((t: { id: number }) => t.id);
  const pos = (id: number) => ids.indexOf(id);
  assert(pos(overdue) < pos(ui) && pos(lateToday) < pos(ui), "overdue first");
  assert(pos(ui) < pos(imp1) && pos(imp1) < pos(imp2) && pos(imp2) < pos(urgent) && pos(urgent) < pos(later));
  assertEquals(pos(notToday), -1);
  assertEquals(r.body.tasks[0].overdue, true);
  assert(r.body.done.some((t: { id: number }) => t.id === doneId));
  assertEquals(r.body.counts.overdue, 2);
  assertEquals(r.body.current_task_id, ids[0]);
});

test("panel ticks → agent reads done; agent ticks → panel sees done", async () => {
  const id = (await call("POST", "/tasks", { body: { title: "tick me", today_date: "today" } })).body.task.id;
  await call("POST", `/tasks/${id}/complete`);
  const seen = await call("GET", `/tasks?status=done&q=tick%20me`, { key: agentKey });
  assertEquals(seen.body.tasks[0].status, "done");
  const id2 = (await call("POST", "/tasks", { body: { title: "agent ticks", today_date: "today" } })).body.task.id;
  const r = await call("POST", `/tasks/${id2}/complete`, { key: agentKey });
  assertEquals(r.body.task.updated_by, "agent");
  const today = await call("GET", "/today");
  assert(today.body.done.some((t: { id: number }) => t.id === id2));
  assert(!today.body.tasks.some((t: { id: number }) => t.id === id2));
  // ticking twice is harmless
  assertEquals((await call("POST", `/tasks/${id2}/complete`, { key: agentKey })).status, 200);
});

test("soft delete → trash → restore", async () => {
  const id = (await call("POST", "/tasks", { body: { title: "delete me", today_date: "today" } })).body.task.id;
  const d = await call("DELETE", `/tasks/${id}`, { key: agentKey });
  assertEquals(d.body.task.in_trash, true);
  assert(!(await call("GET", "/today")).body.tasks.some((t: { id: number }) => t.id === id));
  const trash = await call("GET", "/tasks?status=trash");
  assert(trash.body.tasks.some((t: { id: number }) => t.id === id));
  assertEquals((await call("PATCH", `/tasks/${id}`, { body: { title: "x" } })).status, 409);
  const r = await call("POST", `/tasks/${id}/restore`);
  assertEquals(r.body.task.in_trash, false);
  assert((await call("GET", "/today")).body.tasks.some((t: { id: number }) => t.id === id));
});

test("trash older than 30 days is emptied", async () => {
  const id = (await call("POST", "/tasks", { body: { title: "old trash" } })).body.task.id;
  await call("DELETE", `/tasks/${id}`);
  await sql`update tasks set deleted_at = now() - interval '31 days' where id = ${id}`;
  await call("GET", "/tasks?status=trash");
  assertEquals((await call("GET", `/tasks/${id}`)).status, 404);
});

test("undo: edit, delete, create, tick; activity shows who and what", async () => {
  const id = (await call("POST", "/tasks", { body: { title: "original" } })).body.task.id;
  await call("PATCH", `/tasks/${id}`, { key: agentKey, body: { title: "renamed", urgent: true } });
  const act = await call("GET", `/activity?task_id=${id}`);
  const edit = act.body.activity[0];
  assertEquals(edit.actor, "agent");
  assertEquals(edit.changes.title, { from: "original", to: "renamed" });
  const u = await call("POST", `/activity/${edit.id}/undo`);
  assertEquals(u.body.task.title, "original");
  assertEquals(u.body.task.urgent, false);
  assertEquals((await call("POST", `/activity/${edit.id}/undo`)).status, 409);

  await call("DELETE", `/tasks/${id}`, { key: agentKey });
  const del = (await call("GET", `/activity?task_id=${id}`)).body.activity[0];
  assertEquals(del.action, "delete");
  assertEquals((await call("POST", `/activity/${del.id}/undo`)).body.task.in_trash, false);

  const created = (await call("POST", "/tasks", { key: agentKey, body: { title: "mistake" } })).body.task.id;
  const cr = (await call("GET", `/activity?task_id=${created}`)).body.activity[0];
  assertEquals((await call("POST", `/activity/${cr.id}/undo`)).body.task.in_trash, true);

  await call("POST", `/tasks/${id}/complete`, { key: agentKey });
  const tick = (await call("GET", `/activity?task_id=${id}`)).body.activity[0];
  assertEquals(tick.action, "complete");
  assertEquals((await call("POST", `/activity/${tick.id}/undo`)).body.task.status, "open");
});

test("undo only reverts the fields that change touched", async () => {
  const id = (await call("POST", "/tasks", { body: { title: "a" } })).body.task.id;
  await call("PATCH", `/tasks/${id}`, { body: { title: "b" } });
  const first = (await call("GET", `/activity?task_id=${id}`)).body.activity[0];
  await call("PATCH", `/tasks/${id}`, { body: { notes: "kept" } });
  const u = await call("POST", `/activity/${first.id}/undo`);
  assertEquals([u.body.task.title, u.body.task.notes], ["a", "kept"]);
});

test("idempotency: retried create makes one task; key reuse elsewhere is refused", async () => {
  const headers = { "idempotency-key": "abc-123" };
  const a = await call("POST", "/tasks", { key: agentKey, body: { title: "once" }, headers });
  const b = await call("POST", "/tasks", { key: agentKey, body: { title: "once" }, headers });
  assertEquals(a.body.task.id, b.body.task.id);
  assertEquals(b.headers.get("idempotent-replay"), "true");
  const n = await sql`select count(*)::int as n from tasks where title = 'once'`;
  assertEquals(n[0].n, 1);
  assertEquals((await call("POST", `/tasks/${a.body.task.id}/complete`, { key: agentKey, headers })).status, 422);
  // a different key's same idempotency string is independent
  const c = await call("POST", "/tasks", { key: panelKey, body: { title: "once" }, headers });
  assert(c.body.task.id !== a.body.task.id);
  // failed requests do not burn the key
  const h2 = { "idempotency-key": "retry-after-error" };
  assertEquals((await call("POST", "/tasks", { body: { title: "" }, headers: h2 })).status, 400);
  assertEquals((await call("POST", "/tasks", { body: { title: "fixed" }, headers: h2 })).status, 200);
});

test("PUT /today sets exactly these tasks in this order", async () => {
  await sql`update tasks set today_date = null, today_sort = null`;
  const a = (await call("POST", "/tasks", { body: { title: "p1" } })).body.task.id;
  const b = (await call("POST", "/tasks", { body: { title: "p2" } })).body.task.id;
  const c = (await call("POST", "/tasks", { body: { title: "p3", today_date: "today" } })).body.task.id;
  await sql`update tasks set due_date = null where today_date is null`;
  const r = await call("PUT", "/today", { key: agentKey, body: { task_ids: [b, a] } });
  const ids = r.body.tasks.filter((t: { overdue: boolean }) => !t.overdue).map((t: { id: number }) => t.id);
  assertEquals(ids.slice(0, 2), [b, a]);
  assert(!ids.includes(c), "p3 dropped from today");
  assert(r.body.tasks.find((t: { id: number }) => t.id === b).by_agent);
  const tomorrow = await call("PUT", "/today", { key: agentKey, body: { date: "tomorrow", task_ids: [c] } });
  assertEquals(tomorrow.body.date, TOMORROW);
  assertEquals((await call("PUT", "/today", { body: { task_ids: [999999] } })).status, 400);
});

test("projects: one level of nesting, filter includes sub projects, archive and undo", async () => {
  const top = (await call("POST", "/projects", { key: agentKey, body: { name: "Website", color: "#2a7" } })).body.project;
  const sub = (await call("POST", "/projects", { key: agentKey, body: { name: "Launch", parent_id: top.id } })).body.project;
  assertEquals((await call("POST", "/projects", { body: { name: "too deep", parent_id: sub.id } })).status, 400);
  const t = (await call("POST", "/tasks", { body: { title: "in sub", project_id: sub.id } })).body.task;
  const list = await call("GET", `/tasks?project_id=${top.id}`);
  assert(list.body.tasks.some((x: { id: number }) => x.id === t.id));
  assertEquals((await call("PATCH", `/projects/${sub.id}`, { body: { name: "Launch day" } })).body.project.name, "Launch day");
  await call("DELETE", `/projects/${sub.id}`, { key: agentKey });
  assert(!(await call("GET", "/projects")).body.projects.some((p: { id: number }) => p.id === sub.id));
  const act = (await call("GET", "/activity?actor=agent")).body.activity.find((a: { action: string }) => a.action === "project_archive");
  assertEquals((await call("POST", `/activity/${act.id}/undo`)).body.project.archived, false);
});

test("timer: only pressed ▶ counts; one timer at a time; tick stops it", async () => {
  const a = (await call("POST", "/tasks", { body: { title: "focus a" } })).body.task.id;
  const b = (await call("POST", "/tasks", { body: { title: "focus b" } })).body.task.id;
  const noTimer = (await call("POST", "/tasks", { body: { title: "no timer" } })).body.task.id;
  await call("POST", `/tasks/${a}/focus/start`);
  await sql`update focus_sessions set started_at = now() - interval '25 minutes' where task_id = ${a} and ended_at is null`;
  await call("POST", `/tasks/${b}/focus/start`);
  const fa = await sql`select seconds from focus_sessions where task_id = ${a}`;
  assert(fa[0].seconds >= 1499 && fa[0].seconds <= 1505, `a got ${fa[0].seconds}s`);
  assertEquals((await call("GET", "/focus")).body.focus.task_id, b);
  await call("POST", `/tasks/${b}/complete`);
  assertEquals((await call("GET", "/focus")).body.focus, null);
  assertEquals((await call("POST", `/tasks/${b}/focus/stop`)).status, 409);
  await call("POST", `/tasks/${noTimer}/complete`);
  assertEquals((await call("GET", `/tasks/${noTimer}`)).body.task.focus_seconds, 0);
  assert((await call("GET", `/tasks/${a}`)).body.task.focus_seconds >= 1499);
  const s = await call("GET", "/stats");
  assert(s.body.time_by_task.some((r: { task_id: number }) => r.task_id === a));
  assert(s.body.done_count >= 2);
});

test("a timer left running for hours records one 25 minute round, not hours", async () => {
  const id = (await call("POST", "/tasks", { body: { title: "forgot the timer" } })).body.task.id;
  await call("POST", `/tasks/${id}/focus/start`);
  await sql`update focus_sessions set started_at = now() - interval '3 hours' where task_id = ${id} and ended_at is null`;
  assertEquals((await call("GET", `/tasks/${id}`)).body.task.focus_seconds, 1500);
  assertEquals((await call("POST", `/tasks/${id}/focus/stop`)).body.session.seconds, 1500);
});

test("due soon and overdue flip with the clock", async () => {
  const id = (await call("POST", "/tasks", { body: { title: "call at 10:20", due_date: "today", due_time: "10:20" } })).body.task.id;
  let t = (await call("GET", `/tasks/${id}`)).body.task;
  assertEquals([t.due_soon, t.overdue, t.due_today], [true, false, true]);
  clockNow = at("02:30:00"); // 10:30 local
  t = (await call("GET", `/tasks/${id}`)).body.task;
  assertEquals([t.due_soon, t.overdue], [false, true]);
  clockNow = at("02:00:00");
});

test("every write records an activity row with before and after", async () => {
  const [before] = await sql`select count(*)::int as n from activity_log`;
  const id = (await call("POST", "/tasks", { body: { title: "logged" } })).body.task.id;
  await call("PATCH", `/tasks/${id}`, { body: { notes: "n" } });
  await call("POST", `/tasks/${id}/complete`);
  await call("POST", `/tasks/${id}/reopen`);
  await call("DELETE", `/tasks/${id}`);
  await call("POST", `/tasks/${id}/restore`);
  const rows = await sql`select action, before, after from activity_log where task_id = ${id} order by id`;
  assertEquals(rows.map((r: { action: string }) => r.action), ["create", "update", "complete", "reopen", "delete", "restore"]);
  assert(rows.slice(1).every((r: { before: unknown; after: unknown }) => r.before && r.after));
  const [after] = await sql`select count(*)::int as n from activity_log`;
  assertEquals(after.n - before.n, 6);
  const sync = await call("GET", "/sync");
  assert(sync.body.rev >= after.n);
});

test("rate limit per key", async () => {
  const limited = createApp({ sql, ratePerMinute: 3, log: () => {} });
  const { key } = await createKey(sql, "burst", "agent");
  const codes: number[] = [];
  for (let i = 0; i < 5; i++) {
    const res = await limited(new Request("http://local/sync", { headers: { authorization: `Bearer ${key}` } }));
    await res.body?.cancel();
    codes.push(res.status);
  }
  assertEquals(codes, [200, 200, 200, 429, 429]);
});

test("logs carry no key, header or query string", async () => {
  const lines: string[] = [];
  const logged = createApp({ sql, log: (l) => lines.push(l) });
  await (await logged(new Request("http://local/tasks?q=secret-query", { headers: { authorization: `Bearer ${agentKey}` } }))).text();
  await (await logged(new Request("http://local/tasks", { headers: { authorization: "Bearer tw_wrongwrongwrong" } }))).text();
  const all = lines.join("\n");
  assert(!all.includes(agentKey) && !all.includes("tw_wrong") && !all.includes("secret-query"), all);
  assertEquals(lines.length, 2);
});

test("an unexpected error is logged by its kind only, never its message", async () => {
  const lines: string[] = [];
  const broken = () => { throw new Error("secret-in-error"); };
  const failing = createApp({ sql: broken, log: (l) => lines.push(l) });
  const res = await failing(new Request("http://local/tasks", { headers: { authorization: `Bearer ${agentKey}` } }));
  await res.text();
  assertEquals(res.status, 500);
  const all = lines.join("\n");
  assert(!all.includes("secret-in-error"), all);
  assert(all.includes("error GET /tasks: Error"), all);
});

test("undo of an old edit keeps a newer edit (A→B→C, undo A→B keeps C)", async () => {
  const id = (await call("POST", "/tasks", { body: { title: "A" } })).body.task.id;
  await call("PATCH", `/tasks/${id}`, { body: { title: "B" } });
  const ab = (await call("GET", `/activity?task_id=${id}`)).body.activity[0];
  await call("PATCH", `/tasks/${id}`, { body: { title: "C" } });
  const r = await call("POST", `/activity/${ab.id}/undo`);
  assertEquals(r.status, 409);
  assertEquals(r.body.error, "undo_conflict");
  assertEquals((await call("GET", `/tasks/${id}`)).body.task.title, "C");
});

test("undoing a create stops that task's running timer", async () => {
  const id = (await call("POST", "/tasks", { key: agentKey, body: { title: "timed then undone" } })).body.task.id;
  await call("POST", `/tasks/${id}/focus/start`);
  const cr = (await call("GET", `/activity?task_id=${id}`)).body.activity.find((a: { action: string }) => a.action === "create");
  await call("POST", `/activity/${cr.id}/undo`);
  assertEquals((await call("GET", "/focus")).body.focus, null);
});

test("same Idempotency-Key with a different body is refused", async () => {
  const headers = { "idempotency-key": "body-check" };
  assertEquals((await call("POST", "/tasks", { body: { title: "first" }, headers })).status, 200);
  const r = await call("POST", "/tasks", { body: { title: "second" }, headers });
  assertEquals(r.status, 422);
  assertEquals((await sql`select count(*)::int as n from tasks where title = 'second'`)[0].n, 0);
});

test("PUT /today refuses done tasks", async () => {
  const id = (await call("POST", "/tasks", { body: { title: "already done" } })).body.task.id;
  await call("POST", `/tasks/${id}/complete`);
  const r = await call("PUT", "/today", { body: { task_ids: [id] } });
  assertEquals(r.status, 400);
  assertEquals(r.body.details.not_open, [id]);
});

test("undo skips a field changed later even if it came back (A→B→C→B)", async () => {
  const id = (await call("POST", "/tasks", { body: { title: "A" } })).body.task.id;
  await call("PATCH", `/tasks/${id}`, { body: { title: "B" } });
  const ab = (await call("GET", `/activity?task_id=${id}`)).body.activity[0];
  await call("PATCH", `/tasks/${id}`, { body: { title: "C" } });
  await call("PATCH", `/tasks/${id}`, { body: { title: "B" } });
  assertEquals((await call("POST", `/activity/${ab.id}/undo`)).status, 409);
  assertEquals((await call("GET", `/tasks/${id}`)).body.task.title, "B");
});

test("trash past 30 days clears on a plain sync, without opening trash", async () => {
  const id = (await call("POST", "/tasks", { body: { title: "old trash 2" } })).body.task.id;
  await call("DELETE", `/tasks/${id}`);
  await sql`update tasks set deleted_at = now() - interval '31 days' where id = ${id}`;
  await call("GET", "/sync");
  assertEquals((await sql`select count(*)::int as n from tasks where id = ${id}`)[0].n, 0);
});

test("idempotency: two identical requests at the same moment make one task", async () => {
  const headers = { "idempotency-key": "race-1" };
  const [a, b] = await Promise.all([
    call("POST", "/tasks", { key: agentKey, body: { title: "raced" }, headers }),
    call("POST", "/tasks", { key: agentKey, body: { title: "raced" }, headers }),
  ]);
  assertEquals([a.status, b.status], [200, 200]);
  assertEquals(a.body.task.id, b.body.task.id);
  assertEquals((await sql`select count(*)::int as n from tasks where title = 'raced'`)[0].n, 1);
});

test("idempotency: a failed write leaves neither the change nor the record", async () => {
  const headers = { "idempotency-key": "atomic-1" };
  // project 999999 does not exist: the insert is refused inside the same transaction
  assertEquals((await call("POST", "/tasks", { body: [{ title: "half" }, { title: "bad", project_id: 999999 }], headers })).status, 400);
  assertEquals((await sql`select count(*)::int as n from tasks where title = 'half'`)[0].n, 0);
  assertEquals((await sql`select count(*)::int as n from idempotency_keys where idem_key = 'atomic-1'`)[0].n, 0);
});

test("undo newer, then undo older, gets back to the start (A→B→C)", async () => {
  const id = (await call("POST", "/tasks", { body: { title: "A" } })).body.task.id;
  await call("PATCH", `/tasks/${id}`, { body: { title: "B" } });
  await call("PATCH", `/tasks/${id}`, { body: { title: "C" } });
  const [bc, ab] = (await call("GET", `/activity?task_id=${id}`)).body.activity;
  assertEquals((await call("POST", `/activity/${bc.id}/undo`)).body.task.title, "B");
  assertEquals((await call("POST", `/activity/${ab.id}/undo`)).body.task.title, "A");
});

Deno.test({ name: "close db", sanitizeResources: false, sanitizeOps: false, fn: async () => await sql.end() });
