#!/bin/sh
# Health check for the Minecraft stack. Default prints a human-readable report;
# `--brief` prints one compact line (used by the in-game !doctor tellraw reply);
# `--discord` prints a digest-style Markdown report with a last-hour glance from the
# monitor's health.csv/events.csv (used by the Discord !doctor / /doctor command).
# Pure shell + docker (no just-template braces), so it's reusable from the Justfile
# recipe, notify.sh, and chat-bot.py alike. Run from the project root.
set -u
BED="${BEDROCK_CONTAINER:-bedrock}"
PLY="${PLAYIT_CONTAINER:-playit}"
MODE=full
[ "${1:-}" = "--brief" ] && MODE=brief
[ "${1:-}" = "--discord" ] && MODE=discord

# best-effort: load .env so the webhook-count check sees the configured channels
if [ -f .env ]; then set -a; . ./.env 2>/dev/null || true; set +a; fi

running() {  # echo "up" if the named container is running, else "DOWN"
  [ -n "$(docker ps -q -f "name=^/${1}$" -f status=running 2>/dev/null)" ] && echo up || echo DOWN
}
health() { docker inspect -f '{{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}' "$1" 2>/dev/null || echo none; }

bed=$(running "$BED"); ply=$(running "$PLY"); bedh=$(health "$BED")
trn=$(docker logs --since 15s "$PLY" 2>&1 | grep -c 'tunnel running'); [ "${trn:-0}" -gt 0 ] && tun=up || tun=down

online="?"; names=""
if [ "$bed" = up ]; then
  since=$(date -u +%Y-%m-%dT%H:%M:%S)
  docker exec "$BED" send-command "list" >/dev/null 2>&1
  sleep 0.4
  blob=$(docker logs --since "${since}Z" "$BED" 2>&1)
  online=$(printf '%s\n' "$blob" | sed -nE 's#.*There are ([0-9]+/[0-9]+) players online.*#\1#p' | tail -1)
  [ -n "$online" ] || online="?"
  # gamertags follow on the line after the count (same parse as online_players.py):
  # strip the "[ts INFO]" prefix, take the first non-empty line, reject stray log lines
  case "$online" in
    0/*|"?") ;;
    *) names=$(printf '%s\n' "$blob" | awk '/players online:/{ok=1; next}
         ok { sub(/^\[[^]]*\][ \t]*/, ""); gsub(/^[ \t]+|[ \t\r]+$/, "")
              if ($0 == "") next
              if ($0 ~ /INFO|WARN|ERROR|player/) exit
              print; exit }') ;;
  esac
fi
mem=$(docker stats --no-stream --format '{{.MemUsage}}' "$BED" 2>/dev/null | sed 's| /.*||; s/ //g'); mem=${mem:-?}
cpu=$(docker stats --no-stream --format '{{.CPUPerc}}' "$BED" 2>/dev/null); cpu=${cpu:-?}
rc=$(docker inspect -f '{{.RestartCount}}' "$BED" 2>/dev/null || echo "?")
# "disk" is the HOST filesystem bedrock-data lives on (the whole Mac), not the server's
# footprint — report both so a full host disk and a bloated world are distinguishable.
dfrow=$(df -h bedrock-data 2>/dev/null | awk 'NR==2{print $5" "$4}')
disk=${dfrow%% *}; disk=${disk:-?}
dfree=${dfrow##* }; dfree=${dfree:-?}
worldsz="?"
[ "$MODE" != brief ] && { worldsz=$(du -sh bedrock-data 2>/dev/null | cut -f1); worldsz=${worldsz:-?}; }
hooks=0
for v in DISCORD_WEBHOOK_PLAYER DISCORD_WEBHOOK_SERVER_STATUS DISCORD_WEBHOOK_MONITOR DISCORD_WEBHOOK_CHAT DISCORD_WEBHOOK_BACKUP; do
  eval "val=\${$v:-}"; [ -n "$val" ] && hooks=$((hooks + 1))
done

if [ "$MODE" = brief ]; then
  printf 'bedrock:%s(%s) tunnel:%s players:%s cpu:%s mem:%s restarts:%s disk:%s hooks:%s/5\n' \
    "$bed" "$bedh" "$tun" "$online" "$cpu" "$mem" "$rc" "$disk" "$hooks"
  exit 0
fi

if [ "$MODE" = discord ]; then
  # uptime of the current container process (BSD date first, GNU fallback)
  up_h="?"
  started=$(docker inspect -f '{{.State.StartedAt}}' "$BED" 2>/dev/null | sed -E 's/\.[0-9]+Z?$//; s/Z$//')
  if [ -n "$started" ]; then
    st=$(date -juf '%Y-%m-%dT%H:%M:%S' "$started" +%s 2>/dev/null || date -u -d "$started" +%s 2>/dev/null || echo "")
    if [ -n "$st" ]; then
      d=$(( $(date +%s) - st ))
      if [ "$d" -ge 86400 ]; then up_h="$((d / 86400))d $((d % 86400 / 3600))h"
      elif [ "$d" -ge 3600 ]; then up_h="$((d / 3600))h $((d % 3600 / 60))m"
      else up_h="$((d / 60))m"; fi
    fi
  fi

  # overall traffic light: green = all good, amber = up but degraded, red = down
  if [ "$bed" = up ] && [ "$tun" = up ] && { [ "$bedh" = healthy ] || [ "$bedh" = none ]; }; then dot="🟢"
  elif [ "$bed" = up ]; then dot="🟠"; else dot="🔴"; fi

  # last-hour glance from the monitor's CSVs (same files + spark trick as digest.sh).
  # health.csv rows are ISO UTC so a string compare against an ISO cutoff works.
  HE="bedrock-data/monitoring/health.csv"
  he_files=""; i=99; while [ "$i" -ge 1 ]; do [ -f "$HE.$i" ] && he_files="$he_files $HE.$i"; i=$((i - 1)); done
  [ -f "$HE" ] && he_files="$he_files $HE"
  cut_utc=$(date -u -v-60M +%Y-%m-%dT%H:%M:%S 2>/dev/null || date -u -d '60 minutes ago' +%Y-%m-%dT%H:%M:%S)
  hourly=""
  [ -n "$he_files" ] && hourly=$(awk -F, -v cut="$cut_utc" -v cpu_now="$cpu" -v mem_now="$mem" '
    function tomib(s,  v){ v=s+0; if(s ~ /[Gg]i?B/) return v*1024; if(s ~ /[Kk]i?B/) return v/1024; return v }
    function spark(arr,n,  i,mn,mx,s,lvl,K,idx){
      if(n<1) return ""; mn=arr[1]; mx=arr[1];
      for(i=1;i<=n;i++){ if(arr[i]<mn)mn=arr[i]; if(arr[i]>mx)mx=arr[i] }
      K=(n<24?n:24); s="";
      for(i=0;i<K;i++){ idx=(n<=K? i+1 : int(i*(n-1)/(K-1))+1);
        lvl=(mx>mn)? int((arr[idx]-mn)/(mx-mn)*7+0.5) : 0;
        if(lvl<0)lvl=0; if(lvl>7)lvl=7; s=s blk[lvl] }
      return s }
    BEGIN{ blk[0]="▁";blk[1]="▂";blk[2]="▃";blk[3]="▄";blk[4]="▅";blk[5]="▆";blk[6]="▇";blk[7]="█" }
    FNR==1 { next }
    $1 >= cut {
      n++; c[n]=$3+0; m[n]=tomib($4);
      cs+=c[n]; if(c[n]>cx)cx=c[n];
      ms+=m[n]; if(m[n]>mx)mx=m[n];
      blips+=$5+$6 }
    END{
      if(n<1){ printf "🔥 no monitor samples in the last hour — is the monitor up? (`just monitor-up`)"; exit }
      printf "🔥 CPU: now %s · 1h avg %d%% · max %d%%  %s\n", cpu_now, cs/n, cx, spark(c,n);
      printf "🧠 RAM: now %s · 1h avg %.1fG · max %.1fG  %s\n", mem_now, (ms/n)/1024, mx/1024, spark(m,n);
      printf "📡 tunnel blips (1h): %d", blips }' $he_files)
  [ -n "$hourly" ] || hourly="🔥 no monitor data yet — is the monitor up? (\`just monitor-up\`)"

  # joins/leaves in the last hour. events.csv timestamps come from the bedrock log prefix,
  # and that container is pinned TZ=Europe/London — so the cutoff must be London wall-clock,
  # NOT the host's. Taking it from the host clock made this window silently wrong by the
  # travel offset (5h in Boston: it read the wrong hour of the day entirely).
  EV="bedrock-data/monitoring/events.csv"
  cut_lon=$(TZ=Europe/London date -v-60M '+%Y-%m-%d %H:%M:%S' 2>/dev/null \
            || TZ=Europe/London date -d '60 minutes ago' '+%Y-%m-%d %H:%M:%S')
  ev=$(cat "$EV" "$EV".* 2>/dev/null | awk -F, -v cut="$cut_lon" '
    $1 >= cut && $2 == "connected"    { j++; last=$3 " joined " substr($1, 12, 5) }
    $1 >= cut && $2 == "disconnected" { l++; last=$3 " left " substr($1, 12, 5) }
    END{ printf "%d joins / %d leaves", j, l; if (last != "") printf " · last: %s", last }')

  # chat-command uses in the last hour (commands.csv: time,source,who,command — UK
  # wall-clock, like events.csv). Show the count plus the most recent few, WHO ran WHAT WHEN.
  CMC="bedrock-data/monitoring/commands.csv"
  cmds=$(cat "$CMC" "$CMC".* 2>/dev/null | awk -F, -v cut="$cut_lon" '
    NF>=4 && $1 ~ /^20/ && $1 >= cut { n++; row[n]=substr($1, 12, 5) " " $3 " !" $4 }
    END{
      if (n < 1) { printf "none"; exit }
      printf "%d — ", n
      start=(n > 3 ? n - 2 : 1)
      if (start > 1) printf "… "
      for (i = start; i <= n; i++) printf "%s%s", (i > start ? " · " : ""), row[i] }')

  crashes=$(docker logs "$BED" 2>&1 | grep -c 'free(): invalid next size')
  lastbk=$(ls -t bedrock-data/backups 2>/dev/null | head -1 \
    | sed -nE 's/.*_[0-9]{4}([0-9]{2})([0-9]{2})-([0-9]{2})([0-9]{2})[0-9]{2}$/\2\/\1 \3:\4/p')

  # London, so the header clock agrees with the event/command times printed below it
  # (those come straight out of the UK-stamped CSVs) rather than with the Mac's location.
  printf '🩺 **Server doctor** — %s\n' "$(TZ=Europe/London date '+%a %d %b %H:%M %Z')"
  printf '%s bedrock **%s** (%s) · tunnel %s · up %s · %s restart(s)\n' "$dot" "$bed" "$bedh" "$tun" "$up_h" "$rc"
  if [ -n "$names" ]; then printf '👥 players: **%s** — %s\n' "$online" "$names"
  else printf '👥 players: **%s**\n' "$online"; fi
  printf '%s\n' "$hourly"
  printf '🚪 last hour: %s\n' "$ev"
  printf '⌨️ commands (1h): %s\n' "$cmds"
  printf '💥 crashes since boot: %s · 🗄️ last backup %s\n' "$crashes" "${lastbk:-none}"
  printf '💾 host disk %s used (%s free) · world+backups %s\n' "$disk" "$dfree" "$worldsz"
  exit 0
fi

echo "🩺 Minecraft stack health"
echo "  bedrock   : $bed (health: $bedh)"
echo "  playit    : $ply (tunnel: $tun)"
echo "  players   : $online"
echo "  cpu / mem : $cpu / $mem"
echo "  restarts  : $rc (since container create)"
echo "  host disk : $disk used ($dfree free) — the filesystem bedrock-data lives on"
echo "  world     : $worldsz in bedrock-data (world + backups + monitoring)"
echo "  webhooks  : $hooks/5 Discord channels configured"
