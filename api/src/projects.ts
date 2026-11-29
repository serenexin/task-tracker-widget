// Projects: one level of sub projects. "Delete" archives (收起来); undo or archived:false brings it back.
import type { Sql } from "./db.ts";
import type { Ctx } from "./ctx.ts";
import { HttpError } from "./http.ts";
import { logActivity } from "./activity.ts";
import { parseProjectInput, presentProject, type Row } from "./model.ts";

async function load(sql: Sql, id: number, lock = false): Promise<Row> {
  const [p] = lock
    ? await sql`select * from projects where id = ${id} for update`
    : await sql`select * from projects where id = ${id}`;
  if (!p) throw new HttpError(404, "not_found", `No project with id ${id}.`);
  return p;
}

async function checkParent(sql: Sql, parentId: unknown, selfId: number | null): Promise<void> {
  if (parentId === null || parentId === undefined) return;
  if (parentId === selfId) throw new HttpError(400, "invalid_field", "A project cannot be its own parent.", { field: "parent_id" });
  const [parent] = await sql`select id, parent_id from projects where id = ${parentId as number}`;
  if (!parent) throw new HttpError(400, "invalid_field", `No project with id ${parentId}.`, { field: "parent_id" });
  if (parent.parent_id) {
    throw new HttpError(400, "invalid_field", "Only one level of sub projects: the parent must be a top level project.", { field: "parent_id" });
  }
  if (selfId !== null) {
    const [child] = await sql`select id from projects where parent_id = ${selfId} limit 1`;
    if (child) throw new HttpError(400, "invalid_field", "This project has sub projects, so it must stay top level.", { field: "parent_id" });
  }
}

export async function listProjects(ctx: Ctx, p: URLSearchParams): Promise<Row> {
  const { sql } = ctx;
  const includeArchived = p.get("include_archived") === "true";
  const rows = await sql`
    select pr.*, (select count(*) from tasks t where t.project_id = pr.id and t.status = 'open' and t.deleted_at is null)::int as open_count
    from projects pr ${includeArchived ? sql`` : sql`where pr.archived_at is null`}
    order by coalesce(pr.parent_id, pr.id), pr.parent_id nulls first, pr.sort, pr.id`;
  return { projects: rows.map((r: Row) => presentProject(r, r.open_count as number)) };
}

export async function createProject(ctx: Ctx, body: Row): Promise<Row> {
  const v = parseProjectInput(body, false);
  const p = await ctx.sql.begin(async (tx: Sql) => {
    await checkParent(tx, v.parent_id, null);
    const [row] = await tx`insert into projects ${tx(v)} returning *`;
    await logActivity(tx, ctx.actor, "project_create", { project_id: row.id }, null, row);
    return row;
  });
  return { project: presentProject(p) };
}

export async function updateProject(ctx: Ctx, id: number, body: Row): Promise<Row> {
  const v = parseProjectInput(body, true);
  if (!Object.keys(v).length) throw new HttpError(400, "bad_body", "Send at least one field to change.");
  const p = await ctx.sql.begin(async (tx: Sql) => {
    const before = await load(tx, id, true);
    if ("parent_id" in v) await checkParent(tx, v.parent_id, id);
    const [row] = await tx`update projects set ${tx(v, ...Object.keys(v))}, updated_at = now() where id = ${id} returning *`;
    await logActivity(tx, ctx.actor, "project_update", { project_id: id }, before, row);
    return row;
  });
  return { project: presentProject(p) };
}

export async function archiveProject(ctx: Ctx, id: number): Promise<Row> {
  const p = await ctx.sql.begin(async (tx: Sql) => {
    const before = await load(tx, id, true);
    if (before.archived_at) return before;
    const [row] = await tx`update projects set archived_at = now(), updated_at = now() where id = ${id} returning *`;
    await logActivity(tx, ctx.actor, "project_archive", { project_id: id }, before, row);
    return row;
  });
  return { project: presentProject(p) };
}
