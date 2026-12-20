#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
LUAU_DIR="${LUAU_DIR:-/c/tools/luau}"
bash test/build.sh "$LUAU_DIR/luau.exe"
shopt -s nullglob
for f in host.luau window.luau src/**/*.luau; do
  "$LUAU_DIR/luau-compile.exe" "$f" >/dev/null
done
echo "static compile ok"
if ! command -v tern >/dev/null 2>&1; then
  echo "SKIP tern plugin link/list (tern not found)"
  exit 0
fi
tern plugin link . >/dev/null
tern plugin reload tern-learn-workbench >/dev/null
list="$(tern plugin list --json)"
if command -v jq >/dev/null 2>&1; then
  status="$(printf '%s' "$list" | jq -r '.plugins[]? | select(.id=="tern-learn-workbench") | .status' | head -1)"
else
  status="$(printf '%s' "$list" | tr ',' '\n' | grep -A2 'tern-learn-workbench' | tr -d ' ' | head -5)"
fi
if [ "$status" = "ready" ] || echo "$status" | grep -qi 'ready'; then
  echo "plugin ready"
else
  echo "plugin not ready: $status" >&2
  exit 1
fi
