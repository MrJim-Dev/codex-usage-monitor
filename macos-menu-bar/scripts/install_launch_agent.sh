#!/bin/zsh
set -euo pipefail

MODE="codex-trigger"
INTERVAL_SECONDS="30"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --mode)
      MODE="${2:-}"
      shift 2
      ;;
    --interval)
      INTERVAL_SECONDS="${2:-}"
      shift 2
      ;;
    -h|--help)
      cat <<'HELP'
Install a user LaunchAgent for Codex Usage Monitor.

Usage:
  ./scripts/install_launch_agent.sh [--mode codex-trigger|always] [--interval seconds]

Modes:
  codex-trigger  Start Codex Usage Monitor when Codex is running. Default.
  always         Start Codex Usage Monitor at login and keep checking.

Examples:
  ./scripts/install_launch_agent.sh
  ./scripts/install_launch_agent.sh --mode always
HELP
      exit 0
      ;;
    *)
      echo "Unknown argument: $1" >&2
      exit 2
      ;;
  esac
done

if [[ "$MODE" != "codex-trigger" && "$MODE" != "always" ]]; then
  echo "Mode must be either 'codex-trigger' or 'always'." >&2
  exit 2
fi

if ! [[ "$INTERVAL_SECONDS" =~ '^[0-9]+$' ]] || [[ "$INTERVAL_SECONDS" -lt 10 ]]; then
  echo "Interval must be an integer of at least 10 seconds." >&2
  exit 2
fi

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
LAUNCHER="$ROOT_DIR/scripts/launch_if_needed.sh"
LABEL="com.james.codex-usage-monitor"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
USER_DOMAIN="gui/$(id -u)"

chmod +x "$LAUNCHER" "$ROOT_DIR/scripts/build_app.sh" "$ROOT_DIR/scripts/open_app.sh"
"$ROOT_DIR/scripts/build_app.sh" >/dev/null

mkdir -p "$HOME/Library/LaunchAgents"
cat > "$PLIST" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>$LABEL</string>
  <key>ProgramArguments</key>
  <array>
    <string>$LAUNCHER</string>
    <string>$MODE</string>
  </array>
  <key>RunAtLoad</key>
  <true/>
  <key>StartInterval</key>
  <integer>$INTERVAL_SECONDS</integer>
  <key>StandardOutPath</key>
  <string>/tmp/$LABEL.out.log</string>
  <key>StandardErrorPath</key>
  <string>/tmp/$LABEL.err.log</string>
</dict>
</plist>
PLIST

plutil -lint "$PLIST" >/dev/null
launchctl bootout "$USER_DOMAIN" "$PLIST" >/dev/null 2>&1 || true
launchctl bootstrap "$USER_DOMAIN" "$PLIST"
launchctl enable "$USER_DOMAIN/$LABEL" >/dev/null 2>&1 || true
launchctl kickstart -k "$USER_DOMAIN/$LABEL" >/dev/null 2>&1 || true

echo "Installed $LABEL in $MODE mode."
echo "LaunchAgent: $PLIST"
