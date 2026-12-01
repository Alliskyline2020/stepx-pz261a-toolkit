#!/bin/bash
# 安装/卸载 LaunchAgent：手机插上 USB 后自动完成 点火 → GMS
#   bash install-launch-agent.sh           安装并启动
#   bash install-launch-agent.sh --remove  卸载
P="$HOME/Library/LaunchAgents/com.stepx.gms.plist"
S="$(cd "$(dirname "$0")" && pwd)/gms-up.sh"
LOGDIR="$HOME/Library/Logs"
if [ "${1:-}" = "--remove" ]; then
  launchctl bootout "gui/$(id -u)/com.stepx.gms" 2>/dev/null
  rm -f "$P"; echo "removed"; exit 0
fi
mkdir -p "$HOME/Library/LaunchAgents" "$LOGDIR"
cat > "$P" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>com.stepx.gms</string>
  <key>ProgramArguments</key><array><string>/bin/bash</string><string>$S</string></array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>StandardOutPath</key><string>$LOGDIR/stepx-gms.log</string>
  <key>StandardErrorPath</key><string>$LOGDIR/stepx-gms.log</string>
</dict></plist>
PLIST
launchctl bootout "gui/$(id -u)/com.stepx.gms" 2>/dev/null
launchctl bootstrap "gui/$(id -u)" "$P" && echo "installed: $P"
