// Done counts and time spent, for the agent to read. No chart screen in v1.
import type { Ctx } from "./ctx.ts";
import { dateValue, type Row } from "./model.ts";
import { addDays } from "./time.ts";
import { HttpError } from "./http.ts";

export async function stats(ctx: Ctx, p: URLSearchParams): Promise<Row> {
  const { sql, tz } = ctx;
  const to = dateValue(p.get("to") ?? ctx.now.date, "to", ctx.now)!;
  const from = dateValue(p.get("from") ?? addDays(to, -6), "from", ctx.now)!;
  if (from > to) throw new HttpError(400, "invalid_param", "from must be on or before to.");

  const doneByDay = await sql`
    select (completed_at at time zone ${tz})::date::text as day, count(*)::int as done
    from tasks where status = 'done' and deleted_at is null
      and (completed_at at time zone ${tz})::date between ${from} and ${to}
    group by 1 order by 1`;
  const byTask = await sql`
    select f.task_id, t.title, t.project_id, sum(coalesce(f.seconds, 0))::int as seconds, count(*)::int as sessions
    from focus_sessions f join tasks t on t.id = f.task_id
    where (f.started_at at time zone ${tz})::date between ${from} and ${to} and f.ended_at is not null
    group by f.task_id, t.title, t.project_id order by seconds desc`;
  const byProject = new Map<string, number>();
  for (const r of byTask) {
    const k = r.project_id === null ? "none" : String(r.project_id);
    byProject.set(k, (byProject.get(k) ?? 0) + r.seconds);
  }
  return {
    from,
    to,
    done_count: doneByDay.reduce((a: number, r: Row) => a + (r.done as number), 0),
    done_by_day: doneByDay,
    focus_seconds: byTask.reduce((a: number, r: Row) => a + (r.seconds as number), 0),
    time_by_task: byTask,
    time_by_project: [...byProject].map(([k, seconds]) => ({ project_id: k === "none" ? null : Number(k), seconds })),
  };
}
