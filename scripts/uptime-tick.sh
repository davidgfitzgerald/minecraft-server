#!/usr/bin/env bash
# launchd tick for the daily uptime post. Runs every 15 minutes and posts the previous
# London day's graph the FIRST time it fires at/after 00:05 Europe/London on a London day
# it hasn't already posted for; every other tick exits in milliseconds.
#
# Why not just ask launchd for 00:05? StartCalendarInterval fires on the Mac's *local*
# clock, and launchd resolves that offset when the job is bootstrapped — it does not
# re-resolve when the machine's timezone changes. A host that logged in on America/New_York
# and later switched to Europe/London keeps firing at the old offset, which is how the
# digest ended up landing at 05:05 BST (= 00:05 EDT). Ticking often and deciding the London
# date HERE makes the post land at 00:05 UK wherever the host is and whatever its TZ says.
#
# Free side effect: if the Mac is asleep or off at UK midnight, the digest goes out on the
# first tick after it comes back rather than being skipped for the day.
#
#   scripts/uptime-tick.sh            # a tick (what launchd runs)
#   scripts/uptime-tick.sh --seed     # first install: mark today (London) as done so a mid-day
#                                     # install doesn't post at once. No-op if a stamp exists.
#   scripts/uptime-tick.sh --dry-run  # report what a tick would do; post nothing, stamp nothing
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"; cd "$DIR" || exit 1

# Last London day we successfully posted for. Lives under bedrock-data (gitignored runtime
# state) so it survives reinstalls of the agent but never reaches the repo.
STAMP="bedrock-data/monitoring/uptime-daily.stamp"

MODE="tick"
case "${1:-}" in
  --seed)    MODE="seed" ;;
  --dry-run) MODE="dry" ;;
  "")        ;;
  *) echo "usage: $0 [--seed|--dry-run]"; exit 2 ;;
esac

TODAY="$(TZ=Europe/London date +%Y-%m-%d)"
HHMM="$(TZ=Europe/London date +%H%M)"
NOW="$(TZ=Europe/London date '+%Y-%m-%d %H:%M:%S %Z')"
LAST="$(cat "$STAMP" 2>/dev/null | tr -dc '0-9-')"

stamp_today() { mkdir -p "$(dirname "$STAMP")"; printf '%s\n' "$TODAY" > "$STAMP"; }

if [ "$MODE" = "seed" ]; then
  # Deliberately a no-op once a stamp exists: reinstalling the agent must not be the thing
  # that swallows a digest the host still owes (e.g. it was asleep at UK midnight).
  if [ -n "$LAST" ]; then
    echo "kept $STAMP = $LAST (existing state left alone)"
  else
    stamp_today
    echo "seeded $STAMP = $TODAY (first post will be the next London midnight)"
  fi
  exit 0
fi

# Already posted for this London day — the other ~95 ticks of the day land here.
if [ "$LAST" = "$TODAY" ]; then
  [ "$MODE" = "dry" ] && echo "$NOW — nothing to do: already posted for $TODAY"
  exit 0
fi
# 00:00–00:04 London: the day has rolled over but it isn't 00:05 yet. 10# forces base 10 so
# a leading-zero "0005" isn't read as octal.
if [ "$((10#$HHMM))" -lt 5 ]; then
  [ "$MODE" = "dry" ] && echo "$NOW — waiting: before 00:05 London (last posted: ${LAST:-never})"
  exit 0
fi

if [ "$MODE" = "dry" ]; then
  echo "$NOW — would post the digest for the London day before $TODAY (last posted: ${LAST:-never})"
  exit 0
fi

echo "[$NOW] daily uptime post for the London day before $TODAY (last posted: ${LAST:-never})"
./scripts/uptime.sh yesterday
rc=$?
if [ $rc -eq 0 ]; then
  stamp_today
else
  # Don't stamp: a Discord/render failure retries on the next tick instead of losing the day.
  echo "→ post failed (rc=$rc) — retrying on the next tick"
fi
exit $rc
