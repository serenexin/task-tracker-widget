<h1 align="center">📌 Task Widget</h1>

<p align="center"><b>A to-do list your AI agent runs for you.</b><br>
You talk to your agent. It adds, sorts and ticks.<br>
A tiny pill floating on your Mac shows the <b>one thing to do right now</b>.</p>

<p align="center">
  <img alt="MIT license" src="https://img.shields.io/badge/license-MIT-cdf24a">
  <img alt="macOS 14 or newer" src="https://img.shields.io/badge/macOS-14%2B-111111">
  <img alt="No AI inside the app" src="https://img.shields.io/badge/AI%20bill-%240-cdf24a">
  <img alt="Works with any agent" src="https://img.shields.io/badge/works%20with-any%20AI%20agent-111111">
</p>

<p align="center"><a href="README.zh-CN.md">中文说明</a></p>

<p align="center"><img src="docs/img/pill.png" width="340" alt="The pill: the current task and a 25 minute focus timer"></p>

<p align="center"><img src="docs/img/tour.gif" width="300" alt="The panel: today's list, editing a task, the quadrant view, recent changes with undo"></p>

- **Real screenshots**, made-up tasks.
- **See it in 30 seconds**, no database and no key needed:

```bash
git clone https://github.com/serenexin/task-tracker-widget && cd task-tracker-widget/mac && swift run TaskWidget --demo
```

## 🤔 Why this exists

- **Sticky notes do not stick to a laptop.** And the desk is already full.
- **Your agent can keep your tasks.** But then they live inside a chat, and you keep asking "what should I do now?"
- **Now the answer sits on your screen.** Above every app, every desktop, every full screen window.
- **You only tick.** The agent does the boring part.

## ✨ What you get

| | |
|---|---|
| 🤖 **Agent first** | Anything the panel can do, your agent can do through the API: add, edit, sort, tick, delete. |
| ✍️ **Or type it yourself** | One line at the bottom of the panel, press return. Mark it urgent or important, give it a due date. |
| 🎯 **One task at a time** | The pill shows the current task and a **25 minute focus timer**. Tick it and the next one slides in. |
| ▶ **Pick any task, start now** | Every open task has a **现在做** button: its 25 minutes start and the pill follows it, even if it is not on today's list. |
| ⏰ **Asks when time is up** | After 25 minutes the pill asks **做完了吗?**: done (tick it, 5 minute break), **+25** (another round on the same task) or rest (5 minute break, task stays open). |
| ↩️ **Undo, not permissions** | Every change to a task or project is logged with before and after. **One click puts it back.** Deleted tasks wait 30 days in the trash. |
| ❓ **The agent can ask** | Unsure? It adds the task anyway with a question. You answer on the panel. |
| 🧠 **No AI inside the app** | Zero LLM calls, zero AI bill. The thinking belongs to your agent. |
| ✈️ **Works offline** | The last list shows instantly. Changes queue up and replay without duplicates. |
| 🔒 **Yours only** | The database listens on a private socket on your Mac. Nothing is sent anywhere unless you deploy the cloud option yourself. |

<table>
<tr><th>Today's list</th><th>Quadrants</th><th>Recent changes, with undo</th></tr>
<tr>
<td><img src="docs/img/today.png" width="250" alt="Today's list"></td>
<td><img src="docs/img/quadrant.png" width="250" alt="Quadrant view"></td>
<td><img src="docs/img/activity.png" width="250" alt="Recent changes with undo buttons"></td>
</tr>
</table>

## 🙋 Is this for me?

- ✅ **Yes** if you use a Mac (macOS 14 or newer) and you are fine pasting **one command into Terminal**, or you have an AI coding agent that can do it for you.
- ✅ **Yes** if you already talk to an AI agent all day and want your tasks out of the chat and onto the screen.
- ⚠️ **Know this first:** the panel's own labels are in **Mandarin** (今天 / 象限 / 还原). Task titles are whatever you type.
- ❌ **Not yet:** Windows, iPhone, teams, repeating tasks.

## 🚀 Install

### The easy way: let your AI do it

Paste this to **Claude Code** (or any coding agent that can run commands on your Mac):

```text
Clone https://github.com/serenexin/task-tracker-widget into ~/task-tracker-widget.
It needs Homebrew, Xcode's command line tools (check with: xcode-select -p), deno and postgresql@16.
Install whatever is missing, then run ./scripts/install-local.sh and ./scripts/connect-agent.sh inside it.
When both say done, add a task called "Try Task Widget" to my list.
```

The pill appears on your screen, and a few seconds later your first task shows up on it with a 🤖.

### By hand: three commands

**You need [Homebrew](https://brew.sh) first.** Then:

1. **Tools** (Xcode's command line tools give you Swift; the first half only asks to install them if you do not have them yet):

```bash
xcode-select -p >/dev/null 2>&1 || xcode-select --install; brew install deno postgresql@16
```

2. **The widget:**

```bash
git clone https://github.com/serenexin/task-tracker-widget ~/task-tracker-widget && cd ~/task-tracker-widget && ./scripts/install-local.sh
```

3. **Your agent:**

```bash
./scripts/connect-agent.sh
```

**What step 2 does**

- **Builds the panel** into `~/Applications/Task Widget.app`
- **Creates a private database** that listens on a unix socket only, nothing on the network
- **Starts the API** on `http://127.0.0.1:8787`, this Mac only
- **Puts the panel's key in your Keychain**, never printed
- **Starts all three at login**

**What step 3 does**

- **Makes a key for your agent** in `~/.config/task-widget/agent.key`, readable by you only, never printed
- **Installs the skill** at `~/.claude/skills/task-widget/` so Claude Code knows every call

## 💬 Use it

Just talk to your agent:

| You say | What happens |
|---|---|
| "Today I need to do the slides, review the script and record a video" | Three tasks appear on the panel |
| "Plan my day" | The agent reads everything open and picks today's list |
| "I finished the slides" | It ticks the task, the next one slides into the pill |
| "What should I do now?" | Look at the pill. That one. |

Then pick a task, press **start**, and you have 25 minutes for just that one thing.

- Both sides see each other's changes **within about 3 seconds** while you are at your Mac. After 10 minutes without keyboard or mouse the panel rests, and catches up the moment you are back.
- Tasks the agent touched carry a 🤖.

## 🤖 Any other agent

The skill is one plain file: [`skill/task-widget/SKILL.md`](skill/task-widget/SKILL.md). **Anything that can make HTTP calls** can follow it.

- **An agent on the same Mac:** give it that file. The address and the key are in `~/.config/task-widget/`.
- **An agent somewhere else** (a chat app, a server): put the API in the cloud (below), make a key, and store both in your agent's secret store. Never paste a key into a chat.

```bash
./scripts/keys.sh create my-agent agent
```

- **The key prints once.** Pipe it straight into its home. For a cloud database, put `DATABASE_URL="$(cat "$HOME/Library/Application Support/Task Widget Dev/neon/db-direct.url")"` in front of the command.
- **Two actors exist:** `owner` (you, at the panel) and `agent`. The key decides who the activity log says did it.
- **Keys never expire.** See them with `./scripts/keys.sh list`, retire one with `./scripts/keys.sh revoke <id>`.

## ☁️ Cloud (optional, free)

Only needed when your agent does not live on your Mac. The API and database fit in **one Neon project on the Free plan**.

**You need:** Node.js 20 or newer (`brew install node`), and the Neon command line tool logged in (`npx neonctl@9.5.0 auth` opens your browser once).

1. **Create a Neon project** in a region that runs Neon Functions. Today that is AWS Ohio, N. Virginia, Frankfurt or Singapore; Neon's own docs have the current list.
2. **Save two things** in `~/Library/Application Support/Task Widget Dev/neon/` (chmod 700): the direct connection string as `db-direct.url`, and the project id as `project-id`.
3. **Deploy.** The script migrates, bundles, deploys, then proves that no key and a random key both get 401.

```bash
./scripts/deploy-cloud.sh
```

4. **Point the panel at it:** run the app binary once with `--set-base-url https://your-api`, and pipe a new `owner` key into `--import-key`.

- **Free compute is limited.** The panel stops polling after 10 minutes without keyboard or mouse, so the database can sleep.

## 🧩 How it fits together

```mermaid
flowchart LR
    You(("🙂 You")) -- talk --> Agent["🤖 Your AI agent"]
    You -- tick / type --> Panel["📌 Mac panel<br/>Swift, one NSPanel"]
    Agent -- "HTTP + key" --> API["🚪 API<br/>TypeScript, one handler"]
    Panel -- "HTTP + key" --> API
    API --> DB[("🗄️ Postgres")]
```

| Folder | What is inside |
|---|---|
| `mac/` | **The panel.** Swift and SwiftUI. Pill, today, quadrant, project, timer, notifications, recent changes with undo, trash. |
| `api/` | **The API.** TypeScript. The same handler runs locally on Deno and in the cloud on Node. |
| `db/migrations/` | **The schema.** Row level security on with no policies, so only the server can read. |
| `skill/task-widget/` | **The skill you hand to your agent.** Every call with one example. |
| `scripts/` | `install-local.sh`, `connect-agent.sh`, `keys.sh`, `acceptance.sh`, `deploy-cloud.sh`. |
| `neon/` | **Cloud entry point** for a Neon Function. |

## 🔒 Safety, in code

- **Every route needs a bearer key**, unknown routes included. Keys are stored as SHA-256 hashes.
- **Rate limit:** 300 calls per minute per key.
- **Every task and project write logs before and after**, and can be undone. Timer starts and stops are logged without an undo.
- **The always-on API is boxed in.** It may listen on `127.0.0.1:8787` and touch the database socket, and nothing else: no other file, no other host.
- **`Idempotency-Key` on writes**, so a retry never creates a duplicate.
- **Logs carry method, path and status only**, plus the kind of error when something breaks. No keys, no query text, no error messages.

## 🧪 Tests

**32 API tests**, including the 401 checks, trash, undo and idempotency races:

```bash
cd api && PGHOST="$HOME/Library/Application Support/Task Widget Dev/sock" PGPORT=54329 PGUSER=tw PGDATABASE=task_widget_test deno task test
```

**8 end to end checks** against the running API and panel (see the top of the script for the two key files it reads):

```bash
./scripts/acceptance.sh
```

## ❓ Questions

- **Does it send my tasks anywhere?** No. Local install keeps everything on your Mac.
- **Which AI does it work with?** Any agent that can make HTTP calls. Claude Code works out of the box with the skill.
- **Can I use it without an agent?** Yes. Type in the panel. The agent is the fun part, not a requirement.
- **Wrong day or time?** The API takes your Mac's timezone when you install, and the panel follows the API, so both always agree. After moving to another timezone, run `./scripts/install-local.sh` again (or set `TW_TIMEZONE` first).
- **How do I remove it?** Stop the three background jobs with the line below. Then delete `~/Applications/Task Widget.app`, the three `com.serenexin.task-widget.*` files in `~/Library/LaunchAgents/`, the folders `~/Library/Application Support/Task Widget Dev/` and `~/.config/task-widget/`, and the "Task Widget" entry in Keychain Access.

```bash
for j in app api db; do launchctl bootout "gui/$(id -u)/com.serenexin.task-widget.$j"; done
```

## ⚠️ Known limits (v1)

- **Mac only.**
- **One person.** No sharing, no teams.
- **No repeating tasks.** The agent can add them each day.
- **One display's Spaces at a time.** With "Displays have separate Spaces" on, drag the panel to the display you work on.
- **Notifications need one Allow click** the first time.
- **Starting a timer needs the API running.** Its clock times the round.

## 📄 License

[MIT](LICENSE). Use it, change it, share it.
