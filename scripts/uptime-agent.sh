#!/usr/bin/env bash
# Install / uninstall / inspect a launchd LaunchAgent that posts the daily uptime
# graph for the previous London day to #monitoring at 00:05 UK time. macOS host only
# (the graph needs python3 + matplotlib, which live on the host).
#
# The agent ticks every 15 minutes and scripts/uptime-tick.sh decides whether it's time;
# launchd is NOT trusted to know when UK midnight is, because StartCalendarInterval fires
# on the Mac's local clock and launchd resolves that offset once, at bootstrap. See the
# header of uptime-tick.sh for the full story.
#
#   just uptime-agent install     # set up + schedule the daily post
#   just uptime-agent uninstall    # remove it
#   just uptime-agent status      # is it scheduled?
set -euo pipefail

LABEL="com.mcserver.uptime"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DOMAIN="gui/$(id -u)"
# pyenv shims (python3) + docker + curl must be resolvable in the launchd context
PATHENV="$HOME/.pyenv/shims:/usr/local/bin:/opt/homebrew/bin:/usr/bin:/bin"

install_agent() {
  mkdir -p "$HOME/Library/LaunchAgents" "$DIR/bedrock-data/logs"
  cat > "$PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key>
  <array>
    <string>/bin/bash</string>
    <string>$DIR/scripts/uptime-tick.sh</string>
  </array>
  <key>WorkingDirectory</key><string>$DIR</string>
  <key>EnvironmentVariables</key>
  <dict>
    <key>PATH</key><string>$PATHENV</string>
  </dict>
  <!-- Tick at :05/:20/:35/:50 past every hour. Every real-world UTC offset is a whole
       multiple of 15 minutes, so whatever timezone launchd thinks it's in, one of these
       four lands exactly on the real HH:05 — which is what lets the tick script post at
       00:05 London on the nose instead of merely "within 15 minutes of it". -->
  <key>StartCalendarInterval</key>
  <array>
    <dict><key>Minute</key><integer>5</integer></dict>
    <dict><key>Minute</key><integer>20</integer></dict>
    <dict><key>Minute</key><integer>35</integer></dict>
    <dict><key>Minute</key><integer>50</integer></dict>
  </array>
  <key>StandardOutPath</key><string>$DIR/bedrock-data/logs/uptime-agent.log</string>
  <key>StandardErrorPath</key><string>$DIR/bedrock-data/logs/uptime-agent.log</string>
</dict>
</plist>
EOF
  launchctl bootout "$DOMAIN/$LABEL" 2>/dev/null || true
  # bootstrap can transiently fail with "Input/output error" if the previous instance
  # isn't fully torn down yet — wait for it to leave, then retry a couple of times.
  for _ in 1 2 3 4 5 6; do launchctl print "$DOMAIN/$LABEL" >/dev/null 2>&1 || break; sleep 0.5; done
  for _ in 1 2 3; do launchctl bootstrap "$DOMAIN" "$PLIST" 2>/dev/null && break; sleep 1; done
  launchctl print "$DOMAIN/$LABEL" >/dev/null 2>&1 || { echo "❌ launchctl bootstrap failed for $LABEL"; exit 1; }
  # On a first install, mark today (London) as already posted so installing at 14:00 doesn't
  # fire yesterday's digest 15 minutes later. Self-limiting: --seed leaves an existing stamp
  # alone, so a reinstall never swallows a digest the host still owes.
  "$DIR/scripts/uptime-tick.sh" --seed >/dev/null
  echo "✅ installed: $LABEL  (daily at 00:05 London → #monitoring)"
  echo "   posts     : the previous London day's uptime graph"
  echo "   schedule  : ticks every 15 min; posts on the first tick at/after 00:05 London,"
  echo "               so the time is right wherever this Mac is and whatever its TZ is"
  echo "   agent log : bedrock-data/logs/uptime-agent.log"
  echo "   test now  : just uptime        (on-demand, posts immediately)"
  echo "   remove    : just uptime-agent uninstall"
}

uninstall_agent() {
  launchctl bootout "$DOMAIN/$LABEL" 2>/dev/null || true
  /bin/rm -f "$PLIST"
  echo "🗑  removed $LABEL (no more daily uptime posts)"
}

status_agent() {
  if launchctl print "$DOMAIN/$LABEL" >/dev/null 2>&1; then
    echo "● scheduled: $LABEL  (daily 00:05 London, via a 15-min tick)"
    launchctl print "$DOMAIN/$LABEL" | grep -E "state =|run interval|last exit code" | sed 's/^[[:space:]]*/  /' || true
    echo "  host now  : $(date '+%Y-%m-%d %H:%M %Z')   london now: $(TZ=Europe/London date '+%Y-%m-%d %H:%M %Z')"
    echo "  tick says : $("$DIR/scripts/uptime-tick.sh" --dry-run 2>&1 | head -1)"
  else
    echo "○ not loaded — run: just uptime-agent install"
  fi
}

case "${1:-status}" in
  install)   install_agent ;;
  uninstall) uninstall_agent ;;
  status)    status_agent ;;
  *) echo "usage: $0 {install|uninstall|status}"; exit 1 ;;
esac
