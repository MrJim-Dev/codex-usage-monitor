#!/bin/zsh
set -euo pipefail

MODE="${1:-codex-trigger}"
ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_PATH="$ROOT_DIR/build/Codex Usage Monitor.app"

if [[ ! -d "$APP_PATH" ]]; then
  "$ROOT_DIR/scripts/build_app.sh" >/dev/null
fi

case "$MODE" in
  always)
    open -gj "$APP_PATH"
    ;;
  codex-trigger)
    if pgrep -x "Codex" >/dev/null 2>&1 || pgrep -f "/Applications/Codex.app" >/dev/null 2>&1; then
      open -gj "$APP_PATH"
    fi
    ;;
  *)
    echo "Unknown launch mode: $MODE" >&2
    exit 2
    ;;
esac
