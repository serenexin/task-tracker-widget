// Field rules and the JSON shape an agent reads. Pure functions, no database.
import { addDays, isValidDate, isValidTime, type LocalNow } from "./time.ts";
import { HttpError } from "./http.ts";

export type Row = Record<string, unknown>;

export const QUADRANTS = ["urgent_important", "important", "urgent", "later"] as const;
export type Quadrant = typeof QUADRANTS[number];

export function quadrantOf(urgent: boolean, important: boolean): Quadrant {
  if (urgent && important) return "urgent_important";
  if (important) return "important";
  if (urgent) return "urgent";
  return "later";
}

export function quadrantFlags(q: Quadrant): { urgent: boolean; important: boolean } {
  return { urgent: q === "urgent_important" || q === "urgent", important: q === "urgent_important" || q === "important" };
}

/** Task fields a client may write. Everything else is set by the server. */
export const TASK_FIELDS = [
  "title", "notes", "project_id", "urgent", "important", "due_date", "due_time",
  "today_date", "today_sort", "question", "answer", "status",
] as const;

/** Columns undo may put back. */
export const TASK_UNDO_FIELDS = [
  "title", "notes", "project_id", "urgent", "important", "due_date", "due_time", "today_date",
  "today_sort", "status", "completed_at", "question", "answer", "deleted_at",
] as const;

export const PROJECT_FIELDS = ["name", "parent_id", "color", "icon", "sort", "archived"] as const;
export const PROJECT_UNDO_FIELDS = ["name", "parent_id", "color", "icon", "sort", "archived_at"] as const;

function text(v: unknown, field: string, max: number, required: boolean): string | null {
  if (v === null || v === undefined) {
    if (required) throw new HttpError(400, "invalid_field", `${field} is required.`, { field });
    return null;
  }
  if (typeof v !== "string") throw new HttpError(400, "invalid_field", `${field} must be a string.`, { field });
  const s = v.trim();
  if (required && !s) throw new HttpError(400, "invalid_field", `${field} must not be empty.`, { field });
  if (s.length > max) throw new HttpError(400, "invalid_field", `${field} is longer than ${max} characters.`, { field });
  return s || null;
}

function bool(v: unknown, field: string): boolean {
  if (typeof v !== "boolean") throw new HttpError(400, "invalid_field", `${field} must be true or false.`, { field });
  return v;
}

function intOrNull(v: unknown, field: string): number | null {
  if (v === null) return null;
  if (typeof v !== "number" || !Number.isInteger(v) || Math.abs(v) > 1e9) {
    throw new HttpError(400, "invalid_field", `${field} must be a whole number or null.`, { field });
  }
  return v;
}

/** Accepts YYYY-MM-DD, "today", "tomorrow" or null. */
export function dateValue(v: unknown, field: string, now: LocalNow): string | null {
  if (v === null) return null;
  if (v === "today") return now.date;
  if (v === "tomorrow") return addDays(now.date, 1);
  if (typeof v !== "string" || !isValidDate(v)) {
    throw new HttpError(400, "invalid_field", `${field} must be YYYY-MM-DD, "today", "tomorrow" or null.`, { field });
  }
  return v;
}

function timeValue(v: unknown, field: string): string | null {
  if (v === null) return null;
  if (typeof v !== "string" || !isValidTime(v)) {
    throw new HttpError(400, "invalid_field", `${field} must be HH:MM (24 hour) or null.`, { field });
  }
  return v.slice(0, 5);
}

/** Validates a task body. `partial` = PATCH (only given fields). */
export function parseTaskInput(body: Row, partial: boolean, now: LocalNow): Row {
  const unknown = Object.keys(body).filter((k) => !(TASK_FIELDS as readonly string[]).includes(k) && k !== "quadrant");
  if (unknown.length) {
    throw new HttpError(400, "unknown_field", `Unknown field(s): ${unknown.join(", ")}.`, {
      unknown,
      allowed: [...TASK_FIELDS, "quadrant"],
    });
  }
  const out: Row = {};
  const has = (k: string) => Object.prototype.hasOwnProperty.call(body, k);
  if (!partial || has("title")) out.title = text(body.title, "title", 500, true);
  if (has("notes")) out.notes = text(body.notes, "notes", 5000, false);
  if (has("question")) out.question = text(body.question, "question", 1000, false);
  if (has("answer")) out.answer = text(body.answer, "answer", 1000, false);
  if (has("project_id")) out.project_id = intOrNull(body.project_id, "project_id");
  if (has("quadrant")) {
    if (!(QUADRANTS as readonly unknown[]).includes(body.quadrant)) {
      throw new HttpError(400, "invalid_field", `quadrant must be one of ${QUADRANTS.join(", ")}.`, { field: "quadrant" });
    }
    Object.assign(out, quadrantFlags(body.quadrant as Quadrant));
  }
  if (has("urgent")) out.urgent = bool(body.urgent, "urgent");
  if (has("important")) out.important = bool(body.important, "important");
  if (has("due_date")) out.due_date = dateValue(body.due_date, "due_date", now);
  if (has("due_time")) out.due_time = timeValue(body.due_time, "due_time");
  if (has("today_date")) out.today_date = dateValue(body.today_date, "today_date", now);
  if (has("today_sort")) out.today_sort = intOrNull(body.today_sort, "today_sort");
  if (has("status")) {
    if (body.status !== "open" && body.status !== "done") {
      throw new HttpError(400, "invalid_field", `status must be "open" or "done".`, { field: "status" });
    }
    out.status = body.status;
  }
  return out;
}

export function parseProjectInput(body: Row, partial: boolean): Row {
  const unknown = Object.keys(body).filter((k) => !(PROJECT_FIELDS as readonly string[]).includes(k));
  if (unknown.length) {
    throw new HttpError(400, "unknown_field", `Unknown field(s): ${unknown.join(", ")}.`, { unknown, allowed: PROJECT_FIELDS });
  }
  const has = (k: string) => Object.prototype.hasOwnProperty.call(body, k);
  const out: Row = {};
  if (!partial || has("name")) out.name = text(body.name, "name", 200, true);
  if (has("parent_id")) out.parent_id = intOrNull(body.parent_id, "parent_id");
  if (has("color")) out.color = text(body.color, "color", 32, false);
  if (has("icon")) out.icon = text(body.icon, "icon", 32, false);
  if (has("sort")) out.sort = intOrNull(body.sort, "sort") ?? 0;
  if (has("archived")) out.archived_at = bool(body.archived, "archived") ? new Date().toISOString() : null;
  return out;
}

export function isOverdue(t: Row, now: LocalNow): boolean {
  if (t.status !== "open" || t.deleted_at || !t.due_date) return false;
  const due = t.due_date as string;
  if (due < now.date) return true;
  return due === now.date && !!t.due_time && (t.due_time as string) < now.time;
}

export function minutesUntilDue(t: Row, now: LocalNow): number | null {
  if (!t.due_date || !t.due_time || t.due_date !== now.date) return null;
  const [h, m] = (t.due_time as string).split(":").map(Number);
  const [nh, nm] = now.time.split(":").map(Number);
  return h * 60 + m - (nh * 60 + nm);
}

/** The flat JSON shape every task is returned in. */
export function presentTask(t: Row, now: LocalNow, focusSeconds = 0): Row {
  const overdue = isOverdue(t, now);
  const mins = minutesUntilDue(t, now);
  return {
    id: t.id,
    title: t.title,
    notes: t.notes ?? null,
    project_id: t.project_id ?? null,
    urgent: t.urgent,
    important: t.important,
    quadrant: quadrantOf(t.urgent as boolean, t.important as boolean),
    due_date: t.due_date ?? null,
    due_time: t.due_time ?? null,
    today_date: t.today_date ?? null,
    today_sort: t.today_sort ?? null,
    status: t.status,
    completed_at: t.completed_at ?? null,
    question: t.question ?? null,
    answer: t.answer ?? null,
    needs_answer: !!t.question && !t.answer,
    overdue,
    due_today: t.status === "open" && t.due_date === now.date && !overdue,
    due_soon: t.status === "open" && !overdue && mins !== null && mins <= 30,
    by_agent: t.created_by === "agent" || t.updated_by === "agent",
    created_by: t.created_by,
    updated_by: t.updated_by,
    focus_seconds: focusSeconds,
    in_trash: !!t.deleted_at,
    deleted_at: t.deleted_at ?? null,
    created_at: t.created_at,
    updated_at: t.updated_at,
  };
}

const QUADRANT_RANK: Record<Quadrant, number> = { urgent_important: 0, important: 1, urgent: 2, later: 3 };

/** Today order: overdue, then 🔴 🟡 🔵 ⚪, then the order the agent set, then due time. */
export function compareToday(a: Row, b: Row): number {
  const key = (t: Row) => [
    t.overdue ? 0 : 1,
    QUADRANT_RANK[t.quadrant as Quadrant],
    t.today_sort ?? 1e9,
    (t.due_time as string | null) ?? "99:99",
    t.id as number,
  ];
  const ka = key(a), kb = key(b);
  for (let i = 0; i < ka.length; i++) {
    if (ka[i] < kb[i]) return -1;
    if (ka[i] > kb[i]) return 1;
  }
  return 0;
}

export function presentProject(p: Row, openCount = 0): Row {
  return {
    id: p.id,
    parent_id: p.parent_id ?? null,
    name: p.name,
    color: p.color ?? null,
    icon: p.icon ?? null,
    sort: p.sort,
    archived: !!p.archived_at,
    archived_at: p.archived_at ?? null,
    open_count: openCount,
  };
}

/** JSON-safe snapshot of a row for the activity log. */
export function snapshot(row: Row | null | undefined): Row | null {
  if (!row) return null;
  return JSON.parse(JSON.stringify(row));
}

export function diff(before: Row | null, after: Row | null, fields: readonly string[]): Record<string, { from: unknown; to: unknown }> {
  const out: Record<string, { from: unknown; to: unknown }> = {};
  for (const f of fields) {
    const a = before ? before[f] ?? null : null;
    const b = after ? after[f] ?? null : null;
    if (JSON.stringify(a) !== JSON.stringify(b)) out[f] = { from: a, to: b };
  }
  return out;
}
