#!/bin/bash
# Development install without the app bundle, run as root:
#   sudo Scripts/install-dev.sh [helper-minutes=10]
# 1. copies build/Wand.driver into /Library/Audio/Plug-Ins/HAL and restarts coreaudiod
# 2. stops the SMAppService daemon (dev.vibest.wand.helper) if it is running
# 3. runs .build/release/wand-helper in the background for a bounded time, logging to
#    /Library/Logs/Wand/helper.log and /Library/Application Support/Wand/status.json
set -euo pipefail
cd "$(dirname "$0")/.."
[[ $(id -u) == 0 ]] || { echo "run with sudo" >&2; exit 1; }
MINUTES="${1:-10}"

[[ -x build/Wand.driver/Contents/MacOS/Wand ]] || { echo "build the driver first: bash Scripts/build-driver.sh" >&2; exit 1; }
[[ -x .build/release/wand-helper ]] || { echo "build the helper first: swift build -c release --product wand-helper" >&2; exit 1; }

rm -rf /Library/Audio/Plug-Ins/HAL/Wand.driver
cp -R build/Wand.driver /Library/Audio/Plug-Ins/HAL/
chown -R root:wheel /Library/Audio/Plug-Ins/HAL/Wand.driver
launchctl kickstart -k system/com.apple.audio.coreaudiod
echo "driver installed, coreaudiod restarted"

launchctl bootout system/dev.vibest.wand.helper 2>/dev/null && echo "daemon stopped" || true
pkill -x wand-helper 2>/dev/null || true

# perl alarm: there is no `timeout` on a stock macOS.
mkdir -p /Library/Logs/Wand
nohup perl -e 'alarm shift; exec @ARGV' "$((MINUTES * 60))" .build/release/wand-helper \
    >/Library/Logs/Wand/helper.stdout 2>&1 &
sleep 2
pgrep -x wand-helper >/dev/null && echo "helper running for $MINUTES min (pid $(pgrep -x wand-helper))" \
    || { echo "helper did not start; see /Library/Logs/Wand/helper.log"; exit 1; }
tail -3 /Library/Logs/Wand/helper.log
