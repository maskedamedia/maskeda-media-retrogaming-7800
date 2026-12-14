#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
app="$PWD/dist/Retro7800.app"
binary="$app/Contents/MacOS/Retro7800"
mode="${1:-run}"
case "$mode" in
  run|--debug|--verify|--logs|--telemetry) ;;
  *) echo "Usage: $0 [--debug|--verify|--logs|--telemetry]" >&2; exit 2 ;;
esac
while read -r pid command; do
  if [[ "$command" == "$binary" || "$command" == "$binary "* ]]; then
    kill "$pid"
  fi
done < <(ps -axo pid=,command=)
make package
if [[ "$mode" == --debug ]]; then exec lldb "$binary"; fi
open -n "$app"
case "$mode" in
  --verify) sleep 2; pgrep -x Retro7800 ;;
  --logs|--telemetry) exec /usr/bin/log stream --level debug --predicate 'process == "Retro7800"' ;;
esac
