#!/bin/bash
# Key admin for the Task Widget database on this Mac.
#   ./scripts/keys.sh create <name> <owner|agent>   prints the new key ONCE: pipe it straight into its home, never into a chat
#   ./scripts/keys.sh list
#   ./scripts/keys.sh revoke <id>
# For a cloud database, set DATABASE_URL first (the direct connection string); it wins over the local settings.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DATA="$HOME/Library/Application Support/Task Widget Dev"
command -v deno >/dev/null || { echo "Install deno first: brew install deno"; exit 1; }
export PGHOST="${PGHOST:-$DATA/sock}" PGPORT="${PGPORT:-54329}" PGUSER="${PGUSER:-tw}" PGDATABASE="${PGDATABASE:-task_widget}"
cd "$ROOT/api" && exec deno task keys "$@"
