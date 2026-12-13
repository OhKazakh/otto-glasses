#!/bin/zsh
# Installs two login jobs: the always-on gateway, and the 4:00 daily /clear of the brain.
# Remove with: scripts/install-launchd.sh --uninstall
set -euo pipefail
ROOT="${0:A:h:h}"
AGENTS="$HOME/Library/LaunchAgents"
BUN="$(command -v bun || echo /opt/homebrew/bin/bun)"
mkdir -p "$AGENTS" "$HOME/.otto/logs"
for job in com.otto.gateway com.otto.daily-clear; do
  launchctl bootout "gui/$UID/$job" 2>/dev/null || true
  rm -f "$AGENTS/$job.plist"
done
if [[ "${1:-}" == "--uninstall" ]]; then echo "Removed Otto launchd jobs."; exit 0; fi
for job in com.otto.gateway com.otto.daily-clear; do
  sed -e "s|__ROOT__|$ROOT|g" -e "s|__HOME__|$HOME|g" -e "s|__BUN__|$BUN|g" \
    "$ROOT/scripts/launchd/$job.plist" > "$AGENTS/$job.plist"
  launchctl bootstrap "gui/$UID" "$AGENTS/$job.plist"
done
echo "Installed. Gateway log: ~/.otto/logs/gateway.log  Test page: http://127.0.0.1:8790"
