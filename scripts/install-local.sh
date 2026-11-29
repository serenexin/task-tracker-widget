#!/bin/bash
# Builds and installs Task Widget on this Mac, wired to the LOCAL api + database.
# Safe to re-run. Starts at login via three LaunchAgents (db, api, panel).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="$HOME/Applications/Task Widget.app"
DATA="$HOME/Library/Application Support/Task Widget Dev"
LOGS="$HOME/Library/Logs/Task Widget"
AGENTS="$HOME/Library/LaunchAgents"
# Signs with your first "Apple Development" certificate if you have one (or TW_SIGN_ID), else ad hoc.
SIGN_ID="${TW_SIGN_ID:-$(security find-identity -v -p codesigning 2>/dev/null | sed -n 's/.*"\(Apple Development[^"]*\)".*/\1/p' | head -1)}"
TZ_NAME="${TW_TIMEZONE:-$(readlink /etc/localtime | sed 's#.*/zoneinfo/##')}" # your Mac's timezone unless you set one
for tool in deno swift; do
  command -v "$tool" >/dev/null || { echo "Install $tool first: brew install deno, and xcode-select --install for swift"; exit 1; }
done
DENO="$(command -v deno)"
# Postgres from PATH, or from Homebrew's versioned formulas (those stay off PATH).
PG_BIN="$(dirname "$(command -v postgres 2>/dev/null)" 2>/dev/null || true)"
for v in $(cat "$DATA/pg/PG_VERSION" 2>/dev/null || true) 17 16 15; do # an existing database keeps its version
  [ -x "$PG_BIN/postgres" ] && break
  PG_BIN="$(brew --prefix "postgresql@$v" 2>/dev/null || true)/bin"
done
[ -x "$PG_BIN/postgres" ] || { echo "Install Postgres first: brew install postgresql@16"; exit 1; }
export PGHOST="$DATA/sock" PGPORT=54329 PGUSER=tw PGDATABASE=task_widget
mkdir -p "$LOGS" "$AGENTS" "$HOME/Applications"

echo "1/5 build panel"
(cd "$ROOT/mac" && swift build -c release >/dev/null)
STAGE="$(mktemp -d)/Task Widget.app"
mkdir -p "$STAGE/Contents/MacOS"
cp "$ROOT/mac/.build/release/TaskWidget" "$STAGE/Contents/MacOS/TaskWidget"
cp "$ROOT/mac/Info.plist" "$STAGE/Contents/Info.plist"
# A stable signing identity keeps the Keychain from asking again after every rebuild.
codesign --force --sign "$SIGN_ID" --options runtime "$STAGE" >/dev/null 2>&1 || codesign --force --sign - "$STAGE"
ditto "$STAGE" "$APP"

plist() { # label, program args (xml), extra xml
  cat > "$AGENTS/$1.plist" <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>$1</string>
  <key>ProgramArguments</key><array>$2</array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><dict><key>SuccessfulExit</key><false/></dict>
  <key>StandardOutPath</key><string>$LOGS/$1.log</string>
  <key>StandardErrorPath</key><string>$LOGS/$1.log</string>
  $3
</dict></plist>
PL
}
reload() { # bootout is asynchronous: wait until the old job is gone before bootstrapping again
  launchctl bootout "gui/$(id -u)/$1" 2>/dev/null || true
  for _ in $(seq 1 50); do launchctl print "gui/$(id -u)/$1" >/dev/null 2>&1 || break; sleep 0.2; done
  launchctl bootstrap "gui/$(id -u)" "$AGENTS/$1.plist"
}

echo "2/5 database agent"
if [ ! -d "$DATA/pg" ]; then # first run on this Mac: a private Postgres that listens on a unix socket only
  mkdir -p "$DATA/sock"; chmod 700 "$DATA"
  "$PG_BIN/initdb" -D "$DATA/pg" -U "$PGUSER" --auth=trust -E UTF8 --locale=C >/dev/null
  printf "listen_addresses = ''\nport = %s\nunix_socket_directories = '%s'\nunix_socket_permissions = 0700\n" "$PGPORT" "$DATA/sock" >> "$DATA/pg/postgresql.conf"
fi
"$PG_BIN/pg_ctl" -D "$DATA/pg" status >/dev/null 2>&1 && ! launchctl print "gui/$(id -u)/com.serenexin.task-widget.db" >/dev/null 2>&1 \
  && LC_ALL=C "$PG_BIN/pg_ctl" -D "$DATA/pg" stop -m fast >/dev/null
plist com.serenexin.task-widget.db "<string>$PG_BIN/postgres</string><string>-D</string><string>$DATA/pg</string>" \
  "<key>EnvironmentVariables</key><dict><key>LC_ALL</key><string>C</string></dict>"
reload com.serenexin.task-widget.db
for i in $(seq 1 20); do "$PG_BIN/pg_isready" -h "$PGHOST" -p "$PGPORT" >/dev/null 2>&1 && break; sleep 0.5; done
for db in task_widget task_widget_test; do
  "$PG_BIN/psql" -d postgres -Atc "select 1 from pg_database where datname = '$db'" | grep -q 1 || "$PG_BIN/createdb" "$db"
done
(cd "$ROOT/api" && "$DENO" task migrate >/dev/null 2>&1 && PGDATABASE=task_widget_test "$DENO" task migrate >/dev/null 2>&1)

echo "3/5 local api agent (127.0.0.1:8787)"
# The API may listen on this Mac only and touch the database socket only: no other file, no other host.
plist com.serenexin.task-widget.api "<string>$DENO</string><string>run</string><string>--allow-net=127.0.0.1:8787</string><string>--allow-env</string><string>--allow-read=$PGHOST</string><string>--allow-write=$PGHOST</string><string>$ROOT/api/server.ts</string>" \
  "<key>WorkingDirectory</key><string>$ROOT/api</string>
  <key>EnvironmentVariables</key><dict>
    <key>PGHOST</key><string>$PGHOST</string><key>PGPORT</key><string>$PGPORT</string>
    <key>PGUSER</key><string>$PGUSER</string><key>PGDATABASE</key><string>$PGDATABASE</string>
    <key>TW_TIMEZONE</key><string>$TZ_NAME</string><key>NO_COLOR</key><string>1</string>
  </dict>"
reload com.serenexin.task-widget.api

echo "4/5 panel key → Keychain (created once, never printed)"
if ! security find-generic-password -s "Task Widget" -a api-key >/dev/null 2>&1; then
  (cd "$ROOT/api" && "$DENO" task keys create panel owner 2>/dev/null) | "$APP/Contents/MacOS/TaskWidget" --import-key
else
  echo "   already in Keychain"
fi

echo "5/5 panel agent (starts at login)"
plist com.serenexin.task-widget.app "<string>$APP/Contents/MacOS/TaskWidget</string>" ""
reload com.serenexin.task-widget.app
echo "done. logs: $LOGS"
echo "next: ./scripts/connect-agent.sh connects your AI agent"
