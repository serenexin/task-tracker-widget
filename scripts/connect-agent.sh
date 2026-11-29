#!/bin/bash
# Connects your AI agent to the Task Widget running on this Mac (run install-local.sh first).
#   1. makes a key for the agent and saves it to ~/.config/task-widget/agent.key (private file, never printed)
#   2. saves the API address to ~/.config/task-widget/base-url
#   3. copies the skill to ~/.claude/skills/task-widget so Claude Code can use it
# Safe to re-run: an existing key is kept.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DATA="$HOME/Library/Application Support/Task Widget Dev"
CONF="${TW_CONFIG_DIR:-$HOME/.config/task-widget}"
SKILLS="${TW_SKILLS_DIR:-$HOME/.claude/skills}"
BASE_URL="${BASE_URL:-http://127.0.0.1:8787}"
# The key travels with every call, so the address must be this Mac or an encrypted one (the panel has the same rule).
# Whole-address patterns: nothing may sit between the host and the end (no user@, no look-alike host).
BASE_URL="${BASE_URL%/}"
LOCAL_RE='^http://(127\.0\.0\.1|localhost)(:[0-9]{1,5})?$'
HTTPS_RE='^https://[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?(:[0-9]{1,5})?(/[A-Za-z0-9._~/-]*)?$'
if [[ ! "$BASE_URL" =~ $LOCAL_RE ]] && [[ ! "$BASE_URL" =~ $HTTPS_RE ]]; then
  echo "Use an https:// address, or http://127.0.0.1 for this Mac. Got: $BASE_URL"; exit 1
fi
command -v deno >/dev/null || { echo "Install deno first: brew install deno"; exit 1; }
export PGHOST="${PGHOST:-$DATA/sock}" PGPORT="${PGPORT:-54329}" PGUSER="${PGUSER:-tw}" PGDATABASE="${PGDATABASE:-task_widget}"
mkdir -p "$CONF"; chmod 700 "$CONF"
umask 077 # every file written below is readable by you only

echo "1/3 agent key"
if [ -s "$CONF/agent.key" ]; then
  chmod 600 "$CONF/agent.key"
  echo "   already there, kept"
else
  KEY="$(cd "$ROOT/api" && deno task keys create my-agent agent 2>/dev/null || true)"
  [ -n "$KEY" ] || { echo "Could not make a key. Is the widget installed? Run ./scripts/install-local.sh first."; exit 1; }
  printf '%s\n' "$KEY" > "$CONF/agent.key"
  unset KEY
  echo "   saved to $CONF/agent.key"
fi

echo "2/3 API address"
printf '%s\n' "$BASE_URL" > "$CONF/base-url"
echo "   $BASE_URL"

echo "3/3 skill for Claude Code"
mkdir -p "$SKILLS/task-widget"
cp "$ROOT/skill/task-widget/SKILL.md" "$SKILLS/task-widget/SKILL.md"
echo "   $SKILLS/task-widget"

# The key goes to curl through stdin, so it never shows up in the process list.
code=$(printf 'header = "Authorization: Bearer %s"\n' "$(<"$CONF/agent.key")" | curl -s -K - -o /dev/null -w '%{http_code}' "$BASE_URL/today" || true)
if [ "$code" = 200 ]; then
  echo "done. Tell your agent: add a task called Try Task Widget"
else
  echo "The key is saved, but the API answered $code at $BASE_URL. Check that it is running."
  exit 1
fi
