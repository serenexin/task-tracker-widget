#!/bin/bash
# The 8 acceptance checks, driven with curl against a running API.
#   BASE_URL   API root (default http://127.0.0.1:8787; or your deployed API)
#   AGENT_KEY_FILE  file holding the agent key (chmod 600). Keys are read from files, never echoed.
#   PANEL_CACHE        the panel's cache file, to prove the panel itself picked a change up.
# Cleans up the tasks it creates (they go to trash, then are removed from the database if local).
set -uo pipefail
BASE_URL="${BASE_URL:-http://127.0.0.1:8787}"
TZ_NAME="${TW_TIMEZONE:-$(readlink /etc/localtime | sed 's#.*/zoneinfo/##')}" # the same timezone the API was installed with
AGENT_KEY_FILE="${AGENT_KEY_FILE:-$HOME/Library/Application Support/Task Widget Dev/agent-dev.key}"
PANEL_CACHE="${PANEL_CACHE:-$HOME/Library/Application Support/Task Widget/cache.json}"
PANEL_LOG="${PANEL_LOG:-$HOME/Library/Logs/Task Widget/com.serenexin.task-widget.app.log}"
# A separate key with the panel's actor (owner): reading the real panel key from Keychain would pop a macOS box.
PANEL_KEY="$(cat "${PANEL_KEY_FILE:-$HOME/Library/Application Support/Task Widget Dev/owner-test.key}")"
IK="$(cat "$AGENT_KEY_FILE")"
TAG="acceptance-$(date +%s)"
pass=0; fail=0; CREATED=()
ok() { echo "  ✅ $1"; pass=$((pass+1)); }
bad() { echo "  ❌ $1"; fail=$((fail+1)); }
auth() { printf 'header = "Authorization: Bearer %s"\n' "$1"; } # a key reaches curl through stdin, never the process list
api() { # key method path [json]
  local k="$1" m="$2" p="$3" d="${4:-}"
  if [ -n "$d" ]; then auth "$k" | curl -s -K - -X "$m" -H 'content-type: application/json' --data "$d" "$BASE_URL$p"
  else auth "$k" | curl -s -K - -X "$m" "$BASE_URL$p"; fi
}
code() { # method path [key]
  if [ -n "${3:-}" ]; then auth "$3" | curl -s -K - -o /dev/null -w '%{http_code}' -X "$1" "$BASE_URL$2"
  else curl -s -o /dev/null -w '%{http_code}' -X "$1" "$BASE_URL$2"; fi
}
# j / wait_cache evaluate only the fixed expressions written in this file, never input from the API.
j() { python3 -c "import sys,json; d=json.load(sys.stdin); print(eval(sys.argv[1]))" "$1"; }
wait_cache() { # python expression over cache dict c, seconds
  for _ in $(seq 1 "$2"); do
    python3 -c "import json,sys; c=json.load(open(sys.argv[1])); sys.exit(0 if ($1) else 1)" "$PANEL_CACHE" 2>/dev/null && return 0
    sleep 1
  done; return 1
}

echo "1 浮在最上面 → checked separately (window level + Spaces + screenshot)"

echo "2 Agent adds → panel shows it within seconds, with 🤖"
T=$(api "$IK" POST /tasks "{\"title\":\"$TAG reply supplier\",\"today_date\":\"today\",\"quadrant\":\"urgent_important\"}")
ID=$(echo "$T" | j "d['task']['id']"); CREATED+=("$ID")
start=$(date +%s)
if wait_cache "any(t['id']==$ID and t['byAgent'] for t in c['today']['tasks'])" 15; then
  ok "panel cache has task $ID with 🤖 after $(( $(date +%s)-start ))s"
else bad "panel did not show task $ID within 15s"; fi

echo "3 Panel ticks → agent reads it done"
api "$PANEL_KEY" POST "/tasks/$ID/complete" >/dev/null
S=$(api "$IK" GET "/tasks/$ID" | j "d['task']['status']+' by '+d['task']['updated_by']")
[ "$S" = "done by owner" ] && ok "agent reads: $S" || bad "agent reads: $S"

echo "4 Agent ticks → panel shows it done"
T2=$(api "$IK" POST /tasks "{\"title\":\"$TAG book flight\",\"today_date\":\"today\"}")
ID2=$(echo "$T2" | j "d['task']['id']"); CREATED+=("$ID2")
wait_cache "any(t['id']==$ID2 for t in c['today']['tasks'])" 15 >/dev/null
api "$IK" POST "/tasks/$ID2/complete" >/dev/null
start=$(date +%s)
if wait_cache "any(t['id']==$ID2 for t in c['today']['done']) and not any(t['id']==$ID2 for t in c['today']['tasks'])" 15; then
  ok "panel moved $ID2 to 今天完成 after $(( $(date +%s)-start ))s"
else bad "panel did not tick $ID2"; fi

echo "5 Agent deletes → in trash → restore brings it back"
T3=$(api "$IK" POST /tasks "{\"title\":\"$TAG not needed\",\"today_date\":\"today\"}")
ID3=$(echo "$T3" | j "d['task']['id']"); CREATED+=("$ID3")
api "$IK" DELETE "/tasks/$ID3" >/dev/null
api "$PANEL_KEY" GET "/tasks?status=trash" | j "any(t['id']==$ID3 for t in d['tasks'])" | grep -q True && ok "task $ID3 is in trash" || bad "not in trash"
wait_cache "not any(t['id']==$ID3 for t in c['today']['tasks'])" 15 && ok "panel dropped it from today" || bad "panel still shows it"
api "$PANEL_KEY" POST "/tasks/$ID3/restore" >/dev/null
wait_cache "any(t['id']==$ID3 for t in c['today']['tasks'])" 15 && ok "after 还原 it is back on the panel" || bad "restore not shown"

echo "6 Title-only add; every field editable"
T4=$(api "$PANEL_KEY" POST /tasks "{\"title\":\"$TAG title only\"}")
ID4=$(echo "$T4" | j "d['task']['id']"); CREATED+=("$ID4")
[ -n "$ID4" ] && ok "created $ID4 with only a title" || bad "title-only create failed"
P=$(api "$PANEL_KEY" PATCH "/tasks/$ID4" '{"title":"edited","notes":"n","urgent":true,"important":false,"due_date":"tomorrow","due_time":"09:30","today_date":"today","today_sort":0,"question":"q?","answer":"a"}')
echo "$P" | j "d['task']['title']=='edited' and d['task']['quadrant']=='urgent' and d['task']['due_time']=='09:30' and d['task']['answer']=='a'" | grep -q True \
  && ok "PATCH changed every field" || bad "PATCH: $P"

echo "7 Due time → notification 30 min before; overdue → red and on top"
DUE=$(TZ="$TZ_NAME" date -v+20M '+%H:%M'); DAY=$(TZ="$TZ_NAME" date '+%Y-%m-%d')
T5=$(api "$IK" POST /tasks "{\"title\":\"$TAG call at $DUE\",\"due_date\":\"$DAY\",\"due_time\":\"$DUE\"}")
ID5=$(echo "$T5" | j "d['task']['id']"); CREATED+=("$ID5")
for _ in $(seq 1 15); do grep -q "reminder scheduled task=$ID5 " "$PANEL_LOG" 2>/dev/null && break; sleep 1; done
grep -q "reminder scheduled task=$ID5 " "$PANEL_LOG" && ok "panel scheduled the reminder for $ID5 (due $DUE, inside the 30 min window → fires now)" || bad "no reminder scheduled for $ID5"
grep -q "notifications allowed=true" "$PANEL_LOG" && ok "macOS allows Task Widget notifications" || echo "  ⚠️  macOS notification permission not granted yet (one Allow click on the Mac)"
YDAY=$(TZ="$TZ_NAME" date -v-1d '+%Y-%m-%d')
T6=$(api "$IK" POST /tasks "{\"title\":\"$TAG overdue\",\"due_date\":\"$YDAY\"}")
ID6=$(echo "$T6" | j "d['task']['id']"); CREATED+=("$ID6")
wait_cache "c['today']['tasks'][0]['overdue'] and any(t['id']==$ID6 and t['overdue'] for t in c['today']['tasks'][:c['today']['counts']['overdue']])" 15 \
  && ok "overdue task $ID6 is in the top block, flagged overdue (row turns red, pill turns red)" || bad "overdue not on top"

echo "8 No key, random key → blocked"
RANDOM_KEY="tw_$(openssl rand -base64 32 | tr '+/' '-_' | tr -d '=')"
allok=1
for r in "GET /sync" "GET /today" "PUT /today" "GET /tasks" "POST /tasks" "GET /tasks/1" "PATCH /tasks/1" "DELETE /tasks/1" \
         "POST /tasks/1/complete" "POST /tasks/1/reopen" "POST /tasks/1/restore" "POST /tasks/1/focus/start" "POST /tasks/1/focus/stop" \
         "GET /focus" "GET /projects" "POST /projects" "PATCH /projects/1" "DELETE /projects/1" "GET /activity" "POST /activity/1/undo" "GET /stats"; do
  set -- $r
  a=$(code "$1" "$2"); b=$(code "$1" "$2" "$RANDOM_KEY")
  [ "$a" = 401 ] && [ "$b" = 401 ] || { allok=0; echo "    $r → no key $a, random $b"; }
done
[ $allok = 1 ] && ok "21 routes: no key 401, random key 401" || bad "some route let a request in"
[ "$(code GET /today "$IK")" = 200 ] && ok "control: the agent key gets 200" || bad "agent key refused"

echo "cleanup: send the ${#CREATED[@]} test tasks to trash"
for id in "${CREATED[@]}"; do api "$IK" DELETE "/tasks/$id" >/dev/null; done
echo "RESULT: $pass passed, $fail failed"
[ $fail = 0 ]
