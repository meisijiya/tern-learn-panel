#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
LUAU="${1:-/c/tools/luau/luau.exe}"
missing=0
while IFS= read -r mod; do
  [ -z "$mod" ] && continue
  if [ ! -f "$mod" ]; then echo "missing module: $mod" >&2; missing=1; fi
done < test/modules.txt
[ "$missing" = 0 ] || exit 1
"$LUAU" test/run_tests.luau
if command -v node >/dev/null 2>&1; then
  node test/run_writer_tests.mjs
  node test/run_bridge_tests.mjs
else
  echo "SKIP writer tests (node not found)"
fi
