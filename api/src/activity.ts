// Activity log: every write records who, what, before and after. Undo puts the "before" back.
import type { Sql } from "./db.ts";
import type { Ctx } from "./ctx.ts";
import { HttpError } from "./http.ts";
import { stopRunningFocus } from "./tasks.ts";
import { diff, presentProject, presentTask, PROJECT_UNDO_FIELDS, type Row, snapshot, TASK_UNDO_FIELDS } from "./model.ts";

export async function logActivity(
  tx: Sql,
  actor: string,
  action: string,
  ids: { task_id?: number | null; project_id?: number | null },
  before: Row | null,
  after: Row | null,
  undoesId: number | null = null,
): Promise<void> {
  const b = snapshot(before), a = snapshot(after);
  await tx`
    insert into activity_log (actor, action, task_id, project_id, before, after, undoes_id)
    values (${actor}, ${action}, ${ids.task_id ?? null}, ${ids.project_id ?? null},
            ${b ? tx.json(b) : null}, ${a ? tx.json(a) : null}, ${undoesId})`;
}

const NOT_UNDOABLE = new Set(["focus_start", "focus_stop"]);

function fieldsFor(row: Row): readonly string[] {
  return row.project_id && !row.task_id ? PROJECT_UNDO_FIELDS : TASK_UNDO_FIELDS;
}

function presentActivity(r: Row): Row {
  const before = r.before as Row | null, after = r.after as Row | null;
  return {
    id: r.id,
    at: r.at,
    actor: r.actor,
    action: r.action,
    task_id: r.task_id ?? null,
    project_id: r.project_id ?? null,
    title: (after?.title ?? before?.title ?? after?.name ?? before?.name ?? null),
    changes: diff(before, after, fieldsFor(r)),
    undone_at: r.undone_at ?? null,
    undoable: !r.undone_at && !NOT_UNDOABLE.has(r.action as string),
  };
}

export async function listActivity(ctx: Ctx, params: URLSearchParams): Promise<Row> {
  const limit = Math.min(Math.max(Number(params.get("limit") ?? 50) || 50, 1), 200);
  const { sql } = ctx;
  const conds = [sql`true`];
  const taskId = params.get("task_id");
  if (taskId && /^\d+$/.test(taskId)) conds.push(sql`task_id = ${Number(taskId)}`);
  const actor = params.get("actor");
  if (actor) conds.push(sql`actor = ${actor}`);
  const where = conds.reduce((a, c) => sql`${a} and ${c}`);
  const rows = await sql`select * from activity_log where ${where} order by id desc limit ${limit}`;
  return { activity: rows.map(presentActivity) };
}

export async function undoActivity(ctx: Ctx, id: number): Promise<Row> {
  return await ctx.sql.begin(async (tx: Sql) => {
    const [act] = await tx`select * from activity_log where id = ${id} for update`;
    if (!act) throw new HttpError(404, "not_found", "No such activity.");
    if (act.undone_at) throw new HttpError(409, "already_undone", "This change was already undone.");
    if (NOT_UNDOABLE.has(act.action)) throw new HttpError(400, "not_undoable", "Timer entries cannot be undone.");
    const isProject = !!act.project_id && !act.task_id;
    const table = isProject ? "projects" : "tasks";
    const entityId = isProject ? act.project_id : act.task_id;
    if (!entityId) throw new HttpError(410, "gone", "That item no longer exists (emptied from trash).");
    const [current] = await tx`select * from ${tx(table)} where id = ${entityId} for update`;
    if (!current) throw new HttpError(410, "gone", "That item no longer exists.");

    const before = act.before as Row | null, after = act.after as Row | null;
    const fields = isProject ? PROJECT_UNDO_FIELDS : TASK_UNDO_FIELDS;
    const set: Row = {};
    if (!before) {
      // Undo a create: send it to trash (task) or archive it (project).
      if (isProject) set.archived_at = new Date().toISOString();
      else set.deleted_at = new Date().toISOString();
    } else {
      // Only put back fields that still hold this change's result. A field changed again later
      // keeps its newer value, so undoing an old edit never wipes a newer one.
      const cur = snapshot(current)!;
      const changed = Object.keys(diff(before, after, fields));
      // Fields a later change touched (even back to the same value, A→B→C→B) are left alone.
      const later = await tx`
        select before, after from activity_log
        where id > ${id} and ${isProject ? tx`project_id = ${entityId} and task_id is null` : tx`task_id = ${entityId}`}
          and undone_at is null                              -- already cancelled: no longer stands
          and not (undoes_id is not null and undoes_id > ${id}) -- the cancelling of a later change`;
      const touchedLater = new Set<string>();
      for (const r of later) for (const f of Object.keys(diff(r.before, r.after, fields))) touchedLater.add(f);
      for (const f of changed) {
        if (touchedLater.has(f)) continue;
        if (JSON.stringify(cur[f] ?? null) === JSON.stringify(after?.[f] ?? null)) set[f] = before[f] ?? null;
      }
      if (changed.length && !Object.keys(set).length) {
        throw new HttpError(409, "undo_conflict", "Every field this change touched was changed again later. Undo the newer change first.");
      }
    }
    let updated = current;
    if (Object.keys(set).length) {
      if (!isProject) set.updated_by = ctx.actor;
      [updated] = await tx`
        update ${tx(table)} set ${tx(set, ...Object.keys(set))}, updated_at = now()
        where id = ${entityId} returning *`;
    }
    // A task that leaves the list (trash or done) must not keep a timer running.
    if (!isProject && (updated.deleted_at || updated.status === "done")) await stopRunningFocus(tx, ctx, entityId);
    await tx`update activity_log set undone_at = now() where id = ${id}`;
    await logActivity(tx, ctx.actor, "undo", isProject ? { project_id: entityId } : { task_id: entityId }, current, updated, id);
    return isProject
      ? { undone: id, project: presentProject(updated) }
      : { undone: id, task: presentTask(updated, ctx.now) };
  });
}
