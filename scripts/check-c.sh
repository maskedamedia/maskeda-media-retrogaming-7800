#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../Sources/CProSystem"

flags=(-Iinclude -Ivendor/core -Ivendor/libretro-common/include -D__LIBRETRO__
       -mmacosx-version-min=14.0 -Wall -Wformat-security -Werror)
sources=()
while IFS= read -r -d '' source; do
  sources+=("$source")
done < <(find . -type f -name '*.c' -print0)
xcrun clang "${flags[@]}" -Wextra -fsyntax-only Player.c
xcrun clang "${flags[@]}" -fsyntax-only "${sources[@]}"

# Check header coverage in actual translation units, including platform macros.
xcrun clang "${flags[@]}" -MM "${sources[@]}" | python3 -c '
from pathlib import Path
import sys
included = {Path(name).resolve() for name in sys.stdin.read().split() if name.endswith(".h")}
missing = [str(p) for p in Path(".").rglob("*.h") if p.resolve() not in included]
if missing:
    sys.exit("Headers outside the macOS build: " + ", ".join(missing))
print(f"Checked {len(included)} headers")
'
# Analyzer diagnostics do not affect Clang's exit status by default.
report=$(mktemp)
trap 'rm -f "$report"' EXIT
xcrun clang "${flags[@]}" --analyze -Xanalyzer -analyzer-output=text \
  "${sources[@]}" 2>&1 | tee "$report"
if grep -Eq '(warning|error):' "$report"; then exit 1; fi
echo "Checked ${#sources[@]} C translation units"
