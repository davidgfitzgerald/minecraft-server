# Changelog

All notable changes to this project. Versioning is **date-based** (CalVer
`YYYY.MM.DD`) — each release is stamped with the day it was cut, not a semver
number. The current version also lives in [`VERSION`](VERSION).

> **Multiple releases in one day:** the day's first release is the bare date
> (`2026.06.26`); each subsequent same-day release appends an incrementing micro
> counter starting at `.1` (`2026.06.26.1`, `2026.06.26.2`, …).

---

## Unreleased

_Nothing yet._

---

## 2026.08.11.2

### Fixed

- **Daily uptime post is pinned to 00:05 Europe/London again, wherever the host is.**
  The digest had drifted to 05:05 BST after the host came back from a `UTC-5` trip: launchd's
  `StartCalendarInterval` fires on the Mac's *local* clock and resolves that offset once, when the
  job is bootstrapped — it does not re-resolve when the machine's timezone later changes. The agent
  had been bootstrapped at login on `America/New_York` (Jul 22) and the timezone moved to
  `Europe/London` afterwards (Jul 25), so `Hour 0` kept meaning midnight in Boston.
  The agent now ticks at `:05/:20/:35/:50` past every hour and the new `scripts/uptime-tick.sh`
  decides in London time whether the post is due, recording the last London day posted in
  `bedrock-data/monitoring/uptime-daily.stamp`. Every real UTC offset is a whole multiple of 15
  minutes, so one of those four ticks always lands on the real `HH:05` — the post is at 00:05
  London on the nose, not merely within 15 minutes of it. The graph contents were never affected
  (`uptime_graph.py` already resolves its window with an explicit `Europe/London` zoneinfo).
  Bonus: a digest missed because the Mac was asleep at UK midnight now goes out on the first tick
  after it wakes, instead of being skipped.

- **`events.csv` / `commands.csv` are read and written as UK wall-clock everywhere.**
  Those two files are stamped from the bedrock container's log prefix, and that container is pinned
  `TZ=Europe/London` — but several host-side scripts treated the stamps as "whatever this Mac is set
  to", which stopped being true the moment the Mac travelled. Fixed in one pass:
  - `chat-bot.py` stamped its Discord command rows with the host's `datetime.now()`, interleaving two
    different clocks inside a single CSV. It now writes `Europe/London`, like the in-game rows.
  - `digest.sh` picked the command-audit rows by the **host's** day, so abroad it selected the wrong
    day outright. Now the London day.
  - `doctor.sh` built its "last hour" cutoff from the host clock and string-compared it against
    UK-stamped rows — abroad that swept an entirely wrong slice of the day. Now London, and the
    report header is London too so it agrees with the times printed beneath it.
  - `reconcile.sh` parsed those stamps with host-local `date -j`, putting every epoch out by the
    travel offset and moving the `MAX_AGE_H` recent/old boundary with it. Now parsed as London.
- **Uptime graph counted joins/leaves an hour early for the whole of BST.** `uptime_graph.py` read
  `events.csv` as UTC (`replace(tzinfo=timezone.utc)`) when it is really London wall-clock, which
  dragged the wrong events across the window edges at midnight. Reading the London day 2026-06-25
  went from a wrong `10 joins / 10 leaves` to the correct `11 joins / 8 leaves`. `health.csv` was
  never affected — those stamps are genuine ISO `…Z` UTC and are still read as UTC.

---

## 2026.08.11.1

### Fixed

- **`just down` can no longer end in a zombie — or lie about succeeding.** box64 dying
  mid-stop (an AutoCompaction pass was running at the exact shutdown second) left a zombie
  process the container's PID 1 never reaped: `docker stop` hung to the timeout SIGKILL,
  `compose down` errored, and the recipe printed ✅ anyway over a half-removed stack.
  bedrock now runs with `init: true` (tini forwards signals + reaps zombies), and `just
  down` verifies the stack is actually gone — sweeping leftovers with up to three
  `docker rm -f` + `compose down` passes and failing loudly if anything survives.
- **Discord slash commands no longer listed twice.** Each command existed guild-scoped
  AND globally — a past `on_ready` fallback global sync left permanent global
  registrations nothing ever deleted. The bot now resolves the guild with a
  `fetch_channel` fallback and pushes an empty global set after every guild sync,
  deleting stale global copies on every connect (self-healing, not a one-off cleanup).

### Changed

- **The monitor sips instead of gulps: ~33 docker CLI spawns per 30s tick → ~6 typical.**
  Each spawn is a Go binary launch + daemon round-trip; under memory pressure they added
  up to 85% of a core. Now: one `docker logs` read per window reused by every parser
  (was 3× bedrock + 4× playit), one 3-field `docker inspect` (was 3), one 2-field
  `docker stats` (was 2 — it blocks ~1s internally per call), and an 8×0.25s
  player-count poll with `--tail 200` (was 20×0.1s). Same windows, same fidelity.
  Plus a hard compose ceiling so a future regression can't eat a core again:
  `cpus: 0.5` · `mem_limit: 256m` (steady state ~7MiB) · `pids_limit: 128`.

---

## 2026.08.11

### Fixed

- **healthchecks.io pings could go permanently silent while the server was fine — 41h of
  phantom "down".** The monitor sidecar ran the stock `docker:cli` image (no curl) and
  installed curl **once, at boot**, with `apk add … || true`. The 2026-08-09 18:50 crash-recovery
  recreate started the container before the stack's network was ready, the install failed
  silently, and the curl-only healthchecks.io ping (errors swallowed with `|| true`) no-op'd
  for 41 hours — hc.io reported the server DOWN and the daily digests painted the evening of
  the 9th and all of the 10th red while players were visibly online in the same graphs.
  Discord alerts kept flowing the whole time because `publish_bus` already fell back to
  busybox wget; the ping had no such fallback. Fixed in layers:
  - `scripts/monitor.Dockerfile` (new): curl is baked in at **build** time (`FROM docker:cli`
    + `apk add curl`), where a failure is loud and blocks `docker compose up` — at runtime
    there is no network race and curl always exists. The compose `monitor` service now
    `build:`s this image (`mc-monitor:local`) instead of pulling `docker:cli`.
  - `monitor.sh`: the hc ping falls back to busybox wget when curl is missing, mirroring
    `publish_bus` — the pinger can no longer be silenced by a missing binary.
  - Context for the record: the real outage on the 9th was ~19 min (18:32–18:51 BST, crash +
    stack recreate) plus 16:00–16:20; hc.io's July/August monthly uptime figures understate
    true uptime accordingly.

---

## 2026.07.08

Command-usage audit: every chat-command use — in-game `!` or Discord `!`/`/` —
is now recorded (who, which command, when) and surfaced in the daily digest and
the Discord doctor.

### Added

- **`bedrock-data/monitoring/commands.csv`** (`time,source,who,command`) — the
  shared audit log. Discord uses are appended directly by `chat-bot.py` (both
  `!` text and `/` slash commands, aliases resolved to their canonical name);
  in-game uses are emitted by the chat-bridge pack as `CMDLOG <cmd>|<player>`
  log lines and scraped into the CSV by the monitor each tick — the same
  pattern (and the same size-capped rotation) as `events.csv`. Timestamps are
  local time, like `events.csv`.
- **Doctor (`--discord`) command glance** — a new `⌨️ commands (1h)` line with
  the last hour's count plus the most recent three uses
  (`… 14:20 Dave !map · 14:25 Dave !restart · 14:30 Steve !backup`).
- **Daily digest command breakdown** — a per-person "who ran what, when"
  section for the day:
  `Steve [game]: coords ×2 (last 14:03), backup ×1 (last 14:30)`.

---

## 2026.07.03.1

The "one tp to rule them all" release: `just tp` and `just tp-mount` merge into a
single mount-aware `just tp` that works for anything rideable.

### Changed

- **`just tp` is now mount-aware; `just tp-mount` is gone.** Bedrock has no
  "is riding" selector, so the new `scripts/tp.py` probes instead: it tp's the
  single nearest entity within 2 blocks of the player (excluding players, drops,
  projectiles) — while mounted, that's the mount, and tp'ing a mount carries its
  rider. It then verifies the *player* arrived; if the tp'd entity was actually
  an innocent bystander mob, it's sent back where it stood and the player gets a
  plain tp. On foot with nothing nearby, the selector matches nothing and it
  degrades straight to a plain tp. Works for horses, donkeys, mules, camels,
  boats, minecarts, striders, pigs, llamas — no type whitelist to maintain.
  Relative (`~`) coords skip the probe (arrival can't be verified) and do a
  plain, dismounting tp.

---

## 2026.07.03

The "doctor gets a bedside manner" release: Discord's `!doctor` grows from a
one-liner into a proper digest with a last-hour glance, teleporting (even on
horseback) lands in the Justfile, and `/coords` can no longer hand you someone
else's position.

### Added

- **Discord `!doctor` / `/doctor` is now a digest-style report** (`doctor.sh
  --discord`): traffic-light status, uptime, who's online by name, CPU/RAM
  sparklines for the last hour (from the monitor's CSVs), joins/leaves, tunnel
  blips, crashes since boot, last backup, and disk split into host-filesystem
  vs world+backups so a full Mac and a bloated world are distinguishable.
  In-game `!doctor` keeps the compact `--brief` one-liner.
- **`just tp` and `just tp-mount`** — teleport a player to coords or to another
  player. `tp-mount` teleports the *horse* (rider comes along as a passenger),
  so mounted players arrive still in the saddle instead of being dismounted.
- **`/help`** as a Discord alias of `/commands`, and the command list now has an
  "in-game only" section so Discord users learn `!sleep` exists.
- **Optional per-machine Justfile recipes** — `scripts/.local.just` is imported
  if present and gitignored, for personal helpers that don't belong in the repo.

### Fixed

- **`/coords` could report the *previous* player's position.** `docker logs
  --since` was stamped at second granularity, so two queries in the same
  wall-clock second shared a log window and the second player inherited the
  first's `querytarget` reply. Stamps are now microsecond-precision and the
  parser takes the last match in the window, not the first.
- **Map labels now include Y** — player markers read `name (x,y,z)` instead of
  `name (x,z)`.

---

## 2026.06.30.1

The "`/restart` you can actually use" release. The manual restart command no longer
refuses to run on a server that *looks* healthy — the exact case that bit us when a
player could connect but never spawn (the box64 spawn path wedges while the game loop
keeps answering `list`, so the old health gate said *"no restart needed"*). It's now
unconditional but safe: it warns players, logs who & why, and rate-limits per person.

### Changed

- **`/restart` & `!restart` work any time — the "only if crashed/unreachable" gate is
  gone.** Previously the command refused unless the server failed a live `list` probe
  or was Docker-`unhealthy`, which meant a wedged-but-responsive server (players stuck
  on the loading screen) couldn't be bounced from Discord. The health gate is removed.
- **A reason is now required on Discord.** `/restart` takes a required `reason`
  argument and `!restart <reason>` rejects an empty reason. Every attempt is appended
  to `bedrock-data/restart.log` (`timestamp ⇥ who ⇥ reason`) — gitignored, so no
  gamertags land in the repo.
- **Online players get warned before the bounce.** When anyone's on, `/restart` now
  runs the shared in-game 60s→10s countdown before restarting (it was previously only
  reachable on an already-dead server, so it never warned).
- **Rate limit is now per-requester (default 10m), was global (120s).** One person
  can't bounce-loop the box; keyed off the requester id. Tune with `RESTART_COOLDOWN`.

### Added

- **Restart/shutdown countdowns now post to `#server-status`.** The shared
  `_shutdown-countdown` (used by `just restart`, `just down`, `just recreate`, and the
  new `/restart`) sends a single Discord notice — *"🔄 Server restarting in 60s — N
  player(s) online"* — once at the start of the countdown, so Discord watchers hear
  about a bounce, not just whoever's in-game.

---

## 2026.06.30

The "faster maps & friendlier ops" release: the world map renders far faster and
now shows everyone (online and offline), routine ops got quieter and
self-healing, and the command surface gained `/commands` plus an offline
`/coords`.

### Added

- **`/commands`, and a detailed `!commands`.** Discord gained a `/commands` slash
  command, and both the Discord `!commands` reply and the in-game `!commands`
  listing now spell out every command with a one-line description — driven from a
  single source of truth (`COMMAND_CATALOG` / the in-game registry) so the `/` and
  `!` surfaces stay in lockstep.
- **Offline `/coords <player>` and `!coords`.** Look up a player's last-saved
  position even while they're offline, via a gitignored gamertag→ServerId map that
  fills in automatically as people join (the world DB stores no gamertags). Online
  lookups stay live.
- **Self-healing watchdog (`mc-autoheal`) — automatic recovery from the box64
  "hung but running" crash.** A new `willfarrell/autoheal` container `docker restart`s
  bedrock once its Docker HEALTH goes `unhealthy`. This closes a real gap: when the
  box64 heap-corruption crash kills the server process but leaves the wrapper holding
  PID 1, the container never exits, so `RestartCount` never climbs and the
  `restart: unless-stopped` policy never fires — the server just sits there dead. The
  watchdog is guarded against false positives: bedrock's healthcheck now pins an
  explicit cadence (3 missed game-port pings ≈ 90s before `unhealthy`, never a single
  lag/compaction blip) with a generous `start_period: 180s` so a slow world-load stays
  `starting` rather than tripping a restart, and `just down` removes the container so
  autoheal never fights intentional maintenance.
- **`!restart` / `/restart` — manual server restart from in-game chat or Discord.**
  A human-in-the-loop counterpart to the autoheal watchdog: when the `🔴 SERVER DOWN`
  alert lands, anyone can force a restart without shell access. Abuse-resistant **by
  construction** — the shared `just _restart-request` recipe only restarts when it's
  WARRANTED (the server fails a live `list` probe *or* is Docker-`unhealthy`); a server
  that's actually serving is refused with a friendly "no restart needed", so it can
  never bounce a healthy server people are playing on. A global cooldown
  (`RESTART_COOLDOWN`, default 120s) stops a `/restart` flood from bounce-looping a
  struggling box.
- **`!players` / `/players` (alias `!online` / `/online`).** See who's online from
  in-game chat or Discord. In-game the chat-bridge pack reads the live player list
  straight from the Script API (instant, no host roundtrip); Discord queries the
  running server's `list` via the shared `online_players` parser. Lands in the same
  shared command surface and the `!commands` listing.

### Changed

- **World map renders far faster.** The `mc-tools` image now runs on the host's
  native architecture instead of emulated `linux/amd64`, and the heightmap decode
  is parallelised across worker processes (capped and `nice`d so the live server
  keeps CPU priority). The extract dropped from ~22s to ~8s with byte-identical
  output; tune the worker count with `MAP_WORKERS`.
- **The map shows everyone, coloured by real blocks.** Live renders overlay online
  players (green — live position + gamertag) and offline players (red — last seen),
  with non-overlapping halo labels, and terrain is coloured by its true surface
  block (water, leaves, wool, …) using elevation only for hillshade — instead of a
  flat elevation gradient.
- **`just restart` can restart covertly.** It announces "server is back" to
  `#server-status` only when players were actually online, or when you pass a
  message (`just restart "we're back"`); a restart with nobody online stays silent.
- **Quieter (re)start notifications.** Dropped the per-(re)start "server
  (re)started" Discord/phone ping — it fired on every bounce and was pure noise.
- **Memory-alert thresholds retuned to cut false alarms.** The high-memory alarm
  default rose from `2500` to `3500` MiB (`MONITOR_MEM_ALERT`) and the repeat-reminder
  cooldown from `600`s to `3600`s (`MONITOR_ALERT_COOLDOWN`). Steady-state with a
  player online sits at ~2.5 GiB and held flat for hours without crashing, so the old
  2.5 GiB early-warning was firing every 10 min on normal working set rather than a
  genuine runaway toward the box64 heap crash. 3.5 GiB still leaves headroom on the
  7.8 GiB host. Defaults updated in `docker-compose.yml`; override either in `.env`.

### Fixed

- **`/map` survives the live-DB copy race.** Copying the actively-written world
  LevelDB could capture an inconsistent snapshot that LevelDB then refused to open,
  surfacing as a transient `ERR render-failed`. The copy + extract now retries on a
  fresh snapshot (bounded), so `!map` / `/map` self-heal instead of needing a manual
  re-run.

---

## 2026.06.26.2

The "graceful shutdown & live map" release: lifecycle commands can warn players
before stopping, the map shows who's online, and crash alerts call out
compaction-correlated faults.

### Added

- **Optional pre-shutdown countdown.** Set `SHUTDOWN_COUNTDOWN` (seconds) and
  `down` / `restart` / `recreate` warn online players in-game every 10s
  (60s, 50s, … 10s) before stopping. Off by default; skipped when nobody's
  online (automation never waits for an empty server). Can be set inline for a
  single shutdown. The operator sees the countdown tick down in the terminal,
  and if every player leaves mid-countdown it stops waiting and shuts down at
  once instead of stalling for the full duration.
- **Online-player overlay on the map.** Live `just map` / `!map` / `/map` renders now
  overlay a marker + **gamertag** + live coordinates for every player currently online
  (positions queried from the running server via `online_players.py`). Offline players
  are omitted — the world DB stores no gamertags, so a saved position can't be named.
  Rendering a backup db skips the overlay.

### Changed

- **Crash alert** now flags when a crash lands **during a LevelDB AutoCompaction
  pass** — a common trigger for the box64 heap faults. Makes compaction-correlated
  crashes obvious at a glance (e.g. the idle 15:34 crash that prompted this).

---

## 2026.06.26.1

Justfile audit — trimmed the recipe list (55 → 52 public) and fixed a backup bug.

### Removed

- **`just backup-clean`** — superseded by the automatic rotation that runs after
  every `just backup`. It also kept only the newest 3 and **ignored 🔒 saved
  markers**, so it could delete a snapshot you'd explicitly saved. Use
  `backup-save` / `backup-unsave` + auto-rotation instead.
- **`just crashes`** — its since-boot crash count is already reported by
  `just analyze` (and crash state by `doctor` / the monitor).
- **`just blogs` / `just plogs` / `just bridge-logs`** — folded into one
  parametrized recipe (below).

### Changed

- **`just logs [service]`** now follows all services by default, or a single one:
  `just logs bedrock` · `just logs playit` · `just logs monitor` · `just logs bridge`.
- **`just notify`** (foreground watcher) renamed to **`just notify-run`** for
  symmetry with `bot-run`. The `notify-install` / `-uninstall` / `-running` agent
  recipes are unchanged.
- **`just clean`** no longer references a scratch dir (`_inspect_db`) that was
  never created.

### Added

- **`just notify-logs`** and **`just uptime-logs`** — tail those agents' logs,
  matching the existing `bot-logs`.

---

## 2026.06.26

The "commands & map" release: in-game and Discord now share a command surface,
the world can render itself to a picture, and backups self-rotate.

### Added

- **Shared command surface — `!cmd` in-game *and* `/cmd` (or `!cmd`) in Discord.**
  Both front-ends route to the same host-side recipes, so behaviour and
  rate-limits are identical wherever you type:
  - `!commands` — list available commands.
  - `!coords [player]` — report a player's coordinates (in Discord you pass the
    target, since there's no Discord↔Minecraft identity mapping).
  - `!backup` — trigger a snapshot, **rate-limited to one per requester every
    `BACKUP_COOLDOWN` (default 10 min)** and globally lock-guarded.
  - `!doctor` — run the health report (see below) and reply with a compact line.
  - `!map` — render the overworld and post it to `#map` (rate-limited per
    requester via `MAP_COOLDOWN`, default 5 min).
  - `!mail <player> <message>` / `!shrug` — in-game mailbox (delivered on the
    recipient's next join) and a bit of fun.
- **Discord native slash commands.** `/map`, `/backup`, `/doctor`, `/coords`,
  `/mail`, `/shrug` are registered with Discord's `/` picker (guild-scoped sync,
  instant). The `!` prefix remains fully intact alongside them.
- **World map renderer (`just map`).** Reads the live world's LevelDB in a
  throwaway `mc-tools` container, extracts a surface heightmap, and renders a
  north-up, hill-shaded terrain PNG on the host (`scripts/export_heightmap.py` +
  `scripts/render_map.py`). `!map` / `/map` post it straight to `#map`.
- **`just doctor`** (`scripts/doctor.sh`) — one-shot health report: container
  status, health-check state, restart counts, CPU/mem, disk headroom, and
  configured webhook count. `--brief` prints a single compact line (used by the
  `!doctor` / `/doctor` replies).
- **Backup rotation.** After every `just backup`, `_rotate-backups` keeps the
  newest `BACKUP_KEEP` (default 10) **unsaved** snapshots and prunes older ones.
  Mark a snapshot to keep forever with `just backup-save <name>` (🔒, exempt from
  rotation and from the count); undo with `just backup-unsave <name>`.
- **`VERSION` + this `CHANGELOG.md`.**

### Changed

- **Crash alerting is now fully automated.** The monitor detects the box64
  heap-corruption crash family via the container's `RestartCount` (survives
  container replacement, unlike a log tail) and publishes a `CRASH` alert to
  `#server-status`; log archival also scans for the cause. No manual posting.
- **`just backups`** now shows 🔒 markers and the active keep-count.
- **`.env` / `.env.example`** gained `DISCORD_WEBHOOK_MAP`, `MAP_CHANNEL_ID`, and
  a tuning block (`BACKUP_KEEP`, `BACKUP_COOLDOWN`, `MAP_COOLDOWN`), each with the
  WHAT / WHY / GET documentation style used throughout.

### Data protection

- Identifiable data (gamertags, account IDs, the real world name) is kept out of
  every committable file. Map/player exports use **opaque short ids, not
  gamertags**, and the generated `world-map.png` is gitignored (it renders the
  real world). Real values live only in gitignored files (`.env`, local notes).

---

## Earlier

See the git history before `2026.06.26` for the foundational layers:

- **`just setup` wizard** (Go/Bubbletea) + README rewrite.
- **Two-way Discord ↔ Minecraft chat**, decoupled notifier, reconcile hardening.
- **UK-time uptime graphs** (healthchecks.io-driven status strip) + monitoring.
- **Notifications, safety guards, backups, and the playit-tunnelled Docker stack.**
