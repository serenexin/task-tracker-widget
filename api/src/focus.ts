// Focus timer sessions. One timer runs at a time; starting a new one stops the old one.
// A task ticked without ever pressing ▶ has no sessions, so no time is recorded for it.
// One round is 25 minutes: a session stopped late (panel closed) is capped at 1500 seconds.
import type { Sql } from "./db.ts";
import type { Ctx } from "./ctx.ts";
import { HttpError } from "./http.ts";
import { logActivity } from "./activity.ts";
import { loadTask } from "./tasks.ts";
import type { Row } from "./model.ts";

function presentSession(s: Row): Row {
  return { id: s.id, task_id: s.task_id, started_at: s.started_at, ended_at: s.ended_at ?? null, seconds: s.seconds ?? null };
}

export async function currentFocus(ctx: Ctx): Promise<Row> {
  const [s] = await ctx.sql`select * from focus_sessions where ended_at is null limit 1`;
  return { focus: s ? presentSession(s) : null };
}

export async function startFocus(ctx: Ctx, taskId: number): Promise<Row> {
  const s = await ctx.sql.begin(async (tx: Sql) => {
    const task = await loadTask(tx, taskId, { lock: true });
    if (task.deleted_at) throw new HttpError(409, "in_trash", "Task is in the trash.");
    if (task.status !== "open") throw new HttpError(409, "task_done", "Task is already done. Reopen it first.");
    const [running] = await tx`select * from focus_sessions where ended_at is null for update`;
    if (running && running.task_id === taskId) return running;
    if (running) {
      await tx`update focus_sessions set ended_at = now(), seconds = least(1500, greatest(0, extract(epoch from now() - started_at)::int))
               where id = ${running.id}`;
      await logActivity(tx, ctx.actor, "focus_stop", { task_id: running.task_id }, null, null);
    }
    const [row] = await tx`insert into focus_sessions (task_id) values (${taskId}) returning *`;
    await logActivity(tx, ctx.actor, "focus_start", { task_id: taskId }, null, null);
    return row;
  });
  return { focus: presentSession(s) };
}

export async function stopFocus(ctx: Ctx, taskId: number): Promise<Row> {
  const s = await ctx.sql.begin(async (tx: Sql) => {
    const [row] = await tx`
      update focus_sessions set ended_at = now(), seconds = least(1500, greatest(0, extract(epoch from now() - started_at)::int))
      where task_id = ${taskId} and ended_at is null returning *`;
    if (!row) throw new HttpError(409, "no_timer", "No timer is running for this task.");
    await logActivity(tx, ctx.actor, "focus_stop", { task_id: taskId }, null, null);
    return row;
  });
  return { session: presentSession(s) };
}
