#!/bin/bash
# Cloud = one Neon project (the Free plan is enough): it holds the database AND runs the API as the
# Neon Function "api". Secrets stay in a chmod 700 folder outside the repo:
#   $SECRETS/db-direct.url   the project's direct connection string
#   $SECRETS/project-id      the Neon project id (or export NEON_PROJECT_ID)
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SECRETS="$HOME/Library/Application Support/Task Widget Dev/neon"
PROJECT="${NEON_PROJECT_ID:-$(cat "$SECRETS/project-id" 2>/dev/null || true)}"
[ -n "$PROJECT" ] || { echo "Set yours: export NEON_PROJECT_ID=<your Neon project id>, or write it to $SECRETS/project-id"; exit 1; }
[ -r "$SECRETS/db-direct.url" ] || { echo "Save your Neon direct connection string to $SECRETS/db-direct.url (chmod 600)"; exit 1; }
command -v npx >/dev/null || { echo "Install Node.js 20 or newer first: brew install node"; exit 1; }
[ "$(node -p 'process.versions.node.split(".")[0]')" -ge 20 ] || { echo "Node.js 20 or newer is needed: brew install node"; exit 1; }
TZ_NAME="${TW_TIMEZONE:-$(readlink /etc/localtime | sed 's#.*/zoneinfo/##')}" # your Mac's timezone unless you set one
NEON="npx --yes neonctl@9.5.0"
$NEON me >/dev/null 2>&1 || { echo "Log in to Neon first: $NEON auth"; exit 1; }

echo "1/3 schema → cloud database (direct connection)"
(cd "$ROOT/api" && DATABASE_URL="$(cat "$SECRETS/db-direct.url")" deno task migrate)

echo "2/3 bundle the API for Node and deploy it as the Neon Function 'api'"
(cd "$ROOT/neon" && npm install --no-audit --no-fund >/dev/null && \
  NODE_PATH="$PWD/node_modules" npx esbuild index.ts --bundle --platform=node --format=esm --target=node22 \
  --outfile="$ROOT/build/neon-api/index.mjs")
$NEON functions deploy api --project-id "$PROJECT" --src "$ROOT/build/neon-api" --no-bundle \
  --runtime nodejs24 --env TW_TIMEZONE="$TZ_NAME"

echo "3/3 gate check: anonymous and random key must both be 401"
BASE="$($NEON functions get api --project-id "$PROJECT" -o json | python3 -c 'import sys,json; d=json.load(sys.stdin); print(d.get("invocation_url") or d.get("url") or d.get("function",{}).get("url") or "")')"
[ -n "$BASE" ] || { echo "   could not read the function address from neonctl; check it by hand"; exit 1; }
BASE="${BASE%/}"
a=$(curl -s -o /dev/null -w '%{http_code}' "$BASE/today")
b=$(curl -s -o /dev/null -w '%{http_code}' -H "Authorization: Bearer tw_$(openssl rand -hex 20)" "$BASE/today")
echo "   $BASE  anonymous=$a random=$b"; [ "$a" = 401 ] && [ "$b" = 401 ]
