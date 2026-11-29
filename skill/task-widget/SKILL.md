---
name: task-widget
description: Runs the owner's to-do list on their Task Widget Mac panel through its API. Use when they mention something to do, ask what to do now, or say add a task, plan my day, tick that, 记一下, 今天要做什么.
---

# Task Widget: run your owner's to-do list

Your owner sees their list on a small panel that floats on top of their Mac screen. They mostly talk to you, not to the panel, so **you add, sort, tick and delete** for them. Everything you do shows on the panel within a few seconds, marked 🤖.

## Connection

- **Address:** the one line in `~/.config/task-widget/base-url` (on the same Mac this is `http://127.0.0.1:8787`).
- **Key:** the one line in `~/.config/task-widget/agent.key`. Read it inside the command, never print it, never repeat it in chat.
- Both files are written by `./scripts/connect-agent.sh` in the Task Widget repo. If they are missing, ask the owner to run it.
- Every call: header `Authorization: Bearer <key>`. JSON in, JSON out.
- On writes, send `Idempotency-Key: <any unique string>` so a retry never creates a duplicate.
- Dates are `YYYY-MM-DD` in the owner's timezone. You may also write `"today"` or `"tomorrow"`. Times are `HH:MM`, 24 hour.

From a shell, define this once. It hands the key to curl through stdin, so the key never appears in a command line or the process list:

```bash
tw() { printf 'header = "Authorization: Bearer %s"\n' "$(<"$HOME/.config/task-widget/agent.key")" | curl -s -K - "$@"; }
BASE="$(<"$HOME/.config/task-widget/base-url")"
tw "$BASE/today"
tw -X POST -H 'content-type: application/json' -H 'Idempotency-Key: add-slides-1' -d '{"title":"Presentation slides","today_date":"today"}' "$BASE/tasks"
```

Only call an address that is `https://` or `http://127.0.0.1`: the key travels with every call.

If you run somewhere else (a chat app, a server), your owner gives you the address and the key through your own secret store. The calls are the same.

## Daily routine

1. **Morning: plan today.**
   - `GET /tasks?status=open` to read everything open.
   - Pick what they should do today and send it with `PUT /today`. Priority colour decides the big order; your order decides who goes first inside a colour. To move something up a lot, change its urgent / important.
   - Overdue tasks always appear at the top on their own; you do not need to list them.
2. **During the day: capture.** When they mention something to do, `POST /tasks`. Fill in what you can: project, due date, due time, urgent, important.
3. **Evening: review.**
   - `GET /today` and ask about each task still open.
   - Done → `POST /tasks/:id/complete`.
   - Not needed → `DELETE /tasks/:id` (goes to trash for 30 days).
   - Not done → ask if it moves to tomorrow, then `PATCH /tasks/:id` with `{"today_date": "tomorrow"}`.
4. **When unsure:** still add the task with your best guess, and put your question in `question`. The panel shows ❓ and the question until they answer (`answer` gets filled).

## Priority = two yes/no fields

| quadrant | urgent | important | panel |
|---|---|---|---|
| `urgent_important` | true | true | 🔴 |
| `important` | false | true | 🟡 |
| `urgent` | true | false | 🔵 |
| `later` | false | false | ⚪ |

You can send `quadrant` instead of the two booleans.

## Calls, one example each

```
GET  /today
→ {"date":"2026-01-14","timezone":"Europe/London","counts":{"total":5,"done":1,"open":4,"overdue":1,"needs_answer":0},
   "current_task_id":12,"focus":null,"tasks":[...open, in display order...],"done":[...]}

GET  /tasks?status=open&project_id=3&quadrant=important&due_from=today&due_to=2026-01-30&q=supplier
     status: open | done | all | trash. Done history: /tasks?status=done&done_from=2026-01-01

POST /tasks
{"title":"Reply supplier about MOQ","project_id":3,"quadrant":"urgent_important","due_date":"today","due_time":"17:00","today_date":"today"}
→ {"task":{...}}
POST /tasks   (many at once, up to 100)
{"tasks":[{"title":"Book flight","question":"Which date do you fly?"},{"title":"Pay invoice","due_date":"2026-01-20"}]}
→ {"count":2,"tasks":[...]}

GET   /tasks/12
PATCH /tasks/12            {"title":"Reply supplier (MOQ 5k)","important":true,"due_time":null}
POST  /tasks/12/complete   tick
POST  /tasks/12/reopen     untick
DELETE /tasks/12           to trash (kept 30 days)
POST  /tasks/12/restore    back from trash

PUT /today   {"task_ids":[12,7,9]}               exactly these open tasks for today; your order is kept
                                                  inside each colour (the panel shows overdue, then 🔴 🟡 🔵 ⚪)
PUT /today   {"date":"tomorrow","task_ids":[4,5]} plan another day

GET    /projects                       {"projects":[{"id":3,"parent_id":null,"name":"Website","open_count":4,...}]}
POST   /projects  {"name":"Launch","parent_id":3}   one level of sub projects only
PATCH  /projects/3  {"name":"Website v2"}
DELETE /projects/3                     archives it (archived:false in PATCH brings it back)

POST /tasks/12/focus/start   start the 25 minute timer   POST /tasks/12/focus/stop
GET  /focus                  the running timer, or null

GET  /activity?limit=20&task_id=12   who changed what, with "changes": {"field":{"from":..,"to":..}}
POST /activity/88/undo               put that change back

GET  /stats?from=2026-01-08&to=2026-01-14   done counts per day, focus time per task and project
GET  /sync                           {"rev":123} changes whenever anything changes
```

Task fields you can write: `title` (required to create), `notes`, `project_id`, `urgent`, `important`, `quadrant`, `due_date`, `due_time` (needs `due_date`), `today_date`, `today_sort`, `question`, `answer`, `status` (`open`/`done`).

Fields you read back also include: `overdue`, `due_today`, `due_soon`, `needs_answer`, `by_agent`, `focus_seconds`, `in_trash`, `created_by`, `updated_by`.

## Errors

`{"error":"<code>","message":"<what to fix>"}`. `400` fix the body, `401` key missing or revoked, `404` no such id, `409` state conflict (e.g. task is in trash: restore first), `429` slow down for a minute.

## Safety

You have full access: add, edit, tick, delete. Every change to a task or a project is logged with `agent` as the actor, with before and after, and can be undone from the panel. Timer starts and stops are logged too, but there is nothing to undo there. If your owner says you got something wrong, find it in `GET /activity` and `POST /activity/:id/undo`.
