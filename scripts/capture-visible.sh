#!/usr/bin/env bash

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_BIN="$ROOT_DIR/.build/debug/Retro7800"
OUTPUT_PATH=""
ROM_PATH=""
SETTLE_SECONDS="3"

usage() {
  cat <<'EOF'
Usage:
  scripts/capture-visible.sh --out /path/to/capture.png [--rom /path/to/game.a78] [--settle 3]

Examples:
  scripts/capture-visible.sh --rom ~/Roms/Asteroids.a78 --out /tmp/asteroids.png
  scripts/capture-visible.sh --out /tmp/demo.png --settle 2

Requirements:
  - peekaboo must be installed
  - Screen Recording permission must be granted to peekaboo
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --rom)
      ROM_PATH="${2:-}"
      shift 2
      ;;
    --out)
      OUTPUT_PATH="${2:-}"
      shift 2
      ;;
    --settle)
      SETTLE_SECONDS="${2:-}"
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "Unknown argument: $1" >&2
      usage >&2
      exit 1
      ;;
  esac
done

if [[ -z "$OUTPUT_PATH" ]]; then
  echo "--out is required" >&2
  usage >&2
  exit 1
fi

if [[ -n "$ROM_PATH" && ! -f "$ROM_PATH" ]]; then
  echo "ROM not found: $ROM_PATH" >&2
  exit 1
fi

if ! command -v peekaboo >/dev/null; then
  echo "peekaboo is required on PATH" >&2
  exit 1
fi

mkdir -p "$(dirname "$OUTPUT_PATH")"

if [[ ! -x "$APP_BIN" ]]; then
  (cd "$ROOT_DIR" && swift build >/dev/null)
fi

APP_STDOUT="$(mktemp -t retro7800-capture.XXXXXX.log)"

cleanup() {
  if [[ -n "${APP_PID:-}" ]]; then
    kill "$APP_PID" >/dev/null 2>&1 || true
    wait "$APP_PID" >/dev/null 2>&1 || true
  fi
}
trap cleanup EXIT

APP_ARGS=()
if [[ -n "$ROM_PATH" ]]; then
  APP_ARGS+=(--rom "$ROM_PATH")
fi

"$APP_BIN" ${APP_ARGS[@]+"${APP_ARGS[@]}"} >"$APP_STDOUT" 2>&1 &
APP_PID=$!

WINDOW_READY=0
for _ in {1..30}; do
  if peekaboo list windows --app Retro7800 >/dev/null 2>&1; then
    WINDOW_READY=1
    break
  fi
  sleep 0.5
done

if [[ "$WINDOW_READY" -ne 1 ]]; then
  echo "Retro7800 window did not appear in time" >&2
  echo "App log: $APP_STDOUT" >&2
  exit 1
fi

sleep "$SETTLE_SECONDS"
peekaboo image --app Retro7800 --path "$OUTPUT_PATH" >/dev/null

echo "capture: $OUTPUT_PATH"
echo "log: $APP_STDOUT"
