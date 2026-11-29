// Task routes: list, create, edit, tick, trash, and the today list.
import type { Sql } from "./db.ts";
import type { Ctx } from "./ctx.ts";
import { HttpError } from "./http.ts";
import { logActivity } from "./activity.ts";
import { compareToday, parseTaskInput, presentTask, QUADRANTS, quadrantFlags, type Quadrant, type Row } from "./model.ts";
import { dateValue } from "./model.ts";

const MAX_BATCH = 100;

export async function focusTotals(sql: Sql, ids: number[]): Promise<Map<number, number>> {
  const out = new Map<number, number>();
  if (!ids.length) return out;
  const rows = await sql`
    select task_id, sum(coalesce(seconds, least(1500, extract(epoch from now() - started_at)::int)))::int as s
    from focus_sessions where task_id in ${sql(ids)} group by task_id`;
  for (const r of rows) out.set(r.task_id, r.s);
  return out;
}

async function presentMany(ctx: Ctx, rows: Row[]): Promise<Row[]> {
  const totals = await focusTotals(ctx.sql, rows.map((r) => r.id as number));
  return rows.map((r) => presentTask(r, ctx.now, totals.get(r.id as number) ?? 0));
}

export async function presentOne(ctx: Ctx, row: Row): Promise<Row> {
  return (await presentMany(ctx, [row]))[0];
}

export async function loadTask(sql: Sql, id: number, opts: { lock?: boolean } = {}): Promise<Row> {
  const [row] = opts.lock
    ? await sql`select * from tasks where id = ${id} for update`
    : await sql`select * from tasks where id = ${id}`;
  if (!row) throw new HttpError(404, "not_found", `No task with id ${id}.`);
  return row;
}

function notInTrash(row: Row): void {
  if (row.deleted_at) throw new HttpError(409, "in_trash", `Task ${row.id} is in the trash. POST /tasks/${row.id}/restore first.`);
}

async function checkProject(sql: Sql, projectId: unknown): Promise<void> {
  if (projectId === null || projectId === undefined) return;
  const [p] = await sql`select id from projects where id = ${projectId as number}`;
  if (!p) throw new HttpError(400, "invalid_field", `No project with id ${projectId}.`, { field: "project_id" });
}

function checkDueTime(merged: Row): void {
  if (merged.due_time && !merged.due_date) {
    throw new HttpError(400, "invalid_field", "due_time needs a due_date.", { field: "due_time" });
  }
}

export async function stopRunningFocus(tx: Sql, ctx: Ctx, taskId: number): Promise<void> {
  const [s] = await tx`
    update focus_sessions set ended_at = now(), seconds = least(1500, greatest(0, extract(epoch from now() - started_at)::int))
    where task_id = ${taskId} and ended_at is null returning *`;
  if (s) await logActivity(tx, ctx.actor, "focus_stop", { task_id: taskId }, null, null);
}

// ---------- read ----------

export async function getTask(ctx: Ctx, id: number): Promise<Row> {
  return { task: await presentOne(ctx, await loadTask(ctx.sql, id)) };
}

export async function listTasks(ctx: Ctx, p: URLSearchParams): Promise<Row> {
  const { sql } = ctx;
  const status = p.get("status") ?? "open";
  if (!["open", "done", "all", "trash"].includes(status)) {
    throw new HttpError(400, "invalid_param", "status must be open, done, all or trash.");
  }
  if (status === "trash") await purgeTrash(sql);
  const conds = [status === "trash" ? sql`deleted_at is not null` : sql`deleted_at is null`];
  if (status === "open" || status === "done") conds.push(sql`status = ${status}`);

  const projectId = p.get("project_id");
  if (projectId) {
    if (projectId === "none") conds.push(sql`project_id is null`);
    else if (/^\d+$/.test(projectId)) {
      const id = Number(projectId);
      conds.push(sql`(project_id = ${id} or project_id in (select id from projects where parent_id = ${id}))`);
    } else throw new HttpError(400, "invalid_param", "project_id must be a number or none.");
  }
  const quadrant = p.get("quadrant");
  if (quadrant) {
    if (!(QUADRANTS as readonly string[]).includes(quadrant)) {
      throw new HttpError(400, "invalid_param", `quadrant must be one of ${QUADRANTS.join(", ")}.`);
    }
    const f = quadrantFlags(quadrant as Quadrant);
    conds.push(sql`urgent = ${f.urgent} and important = ${f.important}`);
  }
  const dueFrom = p.get("due_from"), dueTo = p.get("due_to");
  if (dueFrom) conds.push(sql`due_date >= ${dateValue(dueFrom, "due_from", ctx.now)}`);
  if (dueTo) conds.push(sql`due_date <= ${dateValue(dueTo, "due_to", ctx.now)}`);
  const doneFrom = p.get("done_from"), doneTo = p.get("done_to");
  if (doneFrom) conds.push(sql`(completed_at at time zone ${ctx.tz})::date >= ${dateValue(doneFrom, "done_from", ctx.now)}`);
  if (doneTo) conds.push(sql`(completed_at at time zone ${ctx.tz})::date <= ${dateValue(doneTo, "done_to", ctx.now)}`);
  const todayDate = p.get("today_date");
  if (todayDate) conds.push(sql`today_date = ${dateValue(todayDate, "today_date", ctx.now)}`);
  const q = p.get("q");
  if (q) conds.push(sql`(title ilike ${"%" + q + "%"} or notes ilike ${"%" + q + "%"})`);
  if (p.get("needs_answer") === "true") conds.push(sql`question is not null and answer is null`);

  const limit = Math.min(Math.max(Number(p.get("limit") ?? 200) || 200, 1), 500);
  const where = conds.reduce((a, c) => sql`${a} and ${c}`);
  const order = status === "done"
    ? sql`completed_at desc`
    : status === "trash"
    ? sql`deleted_at desc`
    : sql`due_date asc nulls last, due_time asc nulls last, id asc`;
  const rows = await sql`select * from tasks where ${where} order by ${order} limit ${limit}`;
  return { count: rows.length, tasks: await presentMany(ctx, rows) };
}

export async function today(ctx: Ctx): Promise<Row> {
  const { sql, now, tz } = ctx;
  await purgeTrash(sql); // trash empties itself over time, not only when opened
  const d = now.date;
  const rows = await sql`
    select * from tasks where deleted_at is null and (
      (status = 'open' and (today_date = ${d} or due_date <= ${d}))
      or (status = 'done' and (completed_at at time zone ${tz})::date = ${d})
    )`;
  const all = await presentMany(ctx, rows);
  const open = all
    .filter((t) => t.status === "open" && (t.today_date === d || t.overdue || t.due_today))
    .sort(compareToday);
  const done = all
    .filter((t) => t.status === "done")
    .sort((a, b) => String(a.completed_at) < String(b.completed_at) ? -1 : 1);
  const [focus] = await sql`
    select id, task_id, started_at from focus_sessions where ended_at is null limit 1`;
  return {
    date: d,
    timezone: ctx.tz, // the panel formats dates and reminders in this zone, so both sides agree on "today"
    counts: {
      total: open.length + done.length,
      done: done.length,
      open: open.length,
      overdue: open.filter((t) => t.overdue).length,
      needs_answer: open.filter((t) => t.needs_answer).length,
    },
    current_task_id: open[0]?.id ?? null,
    focus: focus ?? null,
    tasks: open,
    done,
  };
}

// ---------- write ----------

export async function createTasks(ctx: Ctx, body: unknown): Promise<Row> {
  const many = Array.isArray(body) || (!!body && typeof body === "object" && Array.isArray((body as Row).tasks));
  const items: unknown[] = Array.isArray(body) ? body : many ? (body as Row).tasks as unknown[] : [body];
  if (!items.length) throw new HttpError(400, "bad_body", "Send at least one task.");
  if (items.length > MAX_BATCH) throw new HttpError(400, "bad_body", `At most ${MAX_BATCH} tasks per call.`);
  const parsed = items.map((it, i) => {
    if (!it || typeof it !== "object" || Array.isArray(it)) {
      throw new HttpError(400, "bad_body", `Item ${i} must be an object.`);
    }
    try {
      const v = parseTaskInput(it as Row, false, ctx.now);
      checkDueTime(v);
      return v;
    } catch (e) {
      if (e instanceof HttpError && many) e.message = `Item ${i}: ${e.message}`;
      throw e;
    }
  });
  const created = await ctx.sql.begin(async (tx: Sql) => {
    const out: Row[] = [];
    for (const v of parsed) {
      await checkProject(tx, v.project_id);
      const row: Row = { ...v, created_by: ctx.actor, updated_by: ctx.actor };
      if (row.status === "done") row.completed_at = new Date().toISOString();
      const [t] = await tx`insert into tasks ${tx(row)} returning *`;
      await logActivity(tx, ctx.actor, "create", { task_id: t.id }, null, t);
      out.push(t);
    }
    return out;
  });
  const presented = await presentMany(ctx, created);
  return many ? { count: presented.length, tasks: presented } : { task: presented[0] };
}

export async function updateTask(ctx: Ctx, id: number, body: Row): Promise<Row> {
  const values = parseTaskInput(body, true, ctx.now);
  if (!Object.keys(values).length) throw new HttpError(400, "bad_body", "Send at least one field to change.");
  const updated = await ctx.sql.begin(async (tx: Sql) => {
    const row = await loadTask(tx, id, { lock: true });
    notInTrash(row);
    checkDueTime({ ...row, ...values });
    if ("project_id" in values) await checkProject(tx, values.project_id);
    if (values.status === "done" && row.status !== "done") values.completed_at = new Date().toISOString();
    if (values.status === "open") values.completed_at = null;
    if (values.status === "done") await stopRunningFocus(tx, ctx, id);
    const set: Row = { ...values, updated_by: ctx.actor };
    const [t] = await tx`update tasks set ${tx(set, ...Object.keys(set))}, updated_at = now() where id = ${id} returning *`;
    await logActivity(tx, ctx.actor, "update", { task_id: id }, row, t);
    return t;
  });
  return { task: await presentOne(ctx, updated) };
}

async function transition(
  ctx: Ctx,
  id: number,
  action: string,
  apply: (row: Row) => Row | null,
  extra?: (tx: Sql) => Promise<void>,
): Promise<Row> {
  const result = await ctx.sql.begin(async (tx: Sql) => {
    const row = await loadTask(tx, id, { lock: true });
    const set = apply(row);
    if (!set) return row; // already in that state: nothing to change, nothing to log
    if (extra) await extra(tx);
    set.updated_by = ctx.actor;
    const [t] = await tx`update tasks set ${tx(set, ...Object.keys(set))}, updated_at = now() where id = ${id} returning *`;
    await logActivity(tx, ctx.actor, action, { task_id: id }, row, t);
    return t;
  });
  return { task: await presentOne(ctx, result) };
}

export function completeTask(ctx: Ctx, id: number): Promise<Row> {
  return transition(ctx, id, "complete", (row) => {
    notInTrash(row);
    return row.status === "done" ? null : { status: "done", completed_at: new Date().toISOString() };
  }, (tx) => stopRunningFocus(tx, ctx, id));
}

export function reopenTask(ctx: Ctx, id: number): Promise<Row> {
  return transition(ctx, id, "reopen", (row) => {
    notInTrash(row);
    return row.status === "open" ? null : { status: "open", completed_at: null };
  });
}

export async function deleteTask(ctx: Ctx, id: number): Promise<Row> {
  const out = await transition(ctx, id, "delete", (row) => {
    return row.deleted_at ? null : { deleted_at: new Date().toISOString() };
  }, (tx) => stopRunningFocus(tx, ctx, id));
  await purgeTrash(ctx.sql);
  return out;
}

export function restoreTask(ctx: Ctx, id: number): Promise<Row> {
  return transition(ctx, id, "restore", (row) => (row.deleted_at ? { deleted_at: null } : null));
}

/** Trash keeps tasks for 30 days, then they are gone for good. */
export async function purgeTrash(sql: Sql): Promise<void> {
  await sql`delete from tasks where deleted_at < now() - interval '30 days'`;
}

/** PUT /today: exactly these open tasks are today's plan. The order is kept inside each priority
 *  colour; the panel still shows overdue first, then 🔴 🟡 🔵 ⚪ (PRD). */
export async function planToday(ctx: Ctx, body: Row): Promise<Row> {
  const allowed = ["task_ids", "date"];
  const unknown = Object.keys(body).filter((k) => !allowed.includes(k));
  if (unknown.length) throw new HttpError(400, "unknown_field", `Unknown field(s): ${unknown.join(", ")}.`, { allowed });
  const ids = body.task_ids;
  if (!Array.isArray(ids) || ids.some((x) => typeof x !== "number" || !Number.isInteger(x))) {
    throw new HttpError(400, "invalid_field", "task_ids must be an array of task ids in the order to do them.", { field: "task_ids" });
  }
  if (new Set(ids).size !== ids.length) throw new HttpError(400, "invalid_field", "task_ids has duplicates.", { field: "task_ids" });
  if (ids.length > 200) throw new HttpError(400, "invalid_field", "At most 200 tasks.", { field: "task_ids" });
  const date = body.date === undefined ? ctx.now.date : dateValue(body.date, "date", ctx.now);
  if (!date) throw new HttpError(400, "invalid_field", "date must not be null.", { field: "date" });

  await ctx.sql.begin(async (tx: Sql) => {
    const listed = ids.length ? await tx`select * from tasks where id in ${tx(ids)} for update` : [];
    const byId = new Map<number, Row>(listed.map((r: Row) => [r.id as number, r]));
    const missing = ids.filter((id) => !byId.has(id) || byId.get(id)!.deleted_at);
    if (missing.length) {
      throw new HttpError(400, "invalid_field", `Not found or in trash: ${missing.join(", ")}.`, { field: "task_ids", missing });
    }
    const notOpen = ids.filter((id) => byId.get(id)!.status !== "open");
    if (notOpen.length) {
      throw new HttpError(400, "invalid_field", `Already done (reopen first): ${notOpen.join(", ")}.`, { field: "task_ids", not_open: notOpen });
    }
    const dropped = await tx`
      select * from tasks where today_date = ${date} and status = 'open' and deleted_at is null
      ${ids.length ? tx`and id not in ${tx(ids)}` : tx``} for update`;
    for (const row of dropped) {
      const [t] = await tx`
        update tasks set today_date = null, today_sort = null, updated_by = ${ctx.actor}, updated_at = now()
        where id = ${row.id} returning *`;
      await logActivity(tx, ctx.actor, "plan_today", { task_id: row.id as number }, row, t);
    }
    for (let i = 0; i < ids.length; i++) {
      const row = byId.get(ids[i])!;
      if (row.today_date === date && row.today_sort === i) continue;
      const [t] = await tx`
        update tasks set today_date = ${date}, today_sort = ${i}, updated_by = ${ctx.actor}, updated_at = now()
        where id = ${row.id} returning *`;
      await logActivity(tx, ctx.actor, "plan_today", { task_id: row.id as number }, row, t);
    }
  });
  if (date === ctx.now.date) return await today(ctx);
  return { date, task_ids: ids };
}
