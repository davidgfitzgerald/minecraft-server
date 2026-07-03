# Ideas — Ops & tooling

Raw brainstorm. Promote any to `../pending/` to commit to building it.

44. **Version pinning + update notifier** — alert when `itzg/minecraft-bedrock-server`
    pulls a new Bedrock version (currently `VERSION: LATEST`), so a breaking update doesn't
    surprise you. Optionally pin and update on command.
45. **Native x86 host migration** — track the real fix for the box64 heap crash: run the
    x86 Bedrock server on native x86 hardware (cloud VM / mini PC) instead of emulation.
46. **`just doctor`** — one command that checks every moving part (containers, tunnel,
    webhooks, launchd agents, disk, .env completeness) and prints a green/red report.
47. **Secret rotation helper** — `just rotate-webhooks` to swap Discord webhook URLs and
    the playit key across `.env` + the chat-bridge pack in one step.
48. **Config drift check** — warn when `docker-compose.yml` changed but the stack hasn't
    been `just recreate`d to apply it.
49. **Resource auto-tuning** — suggest (or apply) `VIEW_DISTANCE` / memory tweaks based on
    observed peak player count and crash history.
50. **Self-test on boot** — after `just up`, automatically run a synthetic join probe +
    webhook ping and report "all systems go" (or what failed) to `#server-status`.
51. **Hot-swappable chat commands (host-driven catalog)** — today a new in-game `!command`
    means editing the chat-bridge pack (`main.js`), which only loads on a server restart —
    blocked while players are online. Make the pack a thin, stable dispatcher that forwards
    unrecognized `!commands` to the host (the `CHATCMD` log→`notify.sh`→`tellraw` channel
    already exists for `!backup`/`!doctor`/`!map`/`!mail`), so most new command *logic* lives
    host-side and never needs a pack reload. For `!commands` to show the current list without
    a round-trip per call, have the host **push** the catalog into the pack on watcher start
    (`scriptevent chatbridge:catalog <json>` → cached in the pack, printed locally/instantly).
    Native commands needing the live player object (`coords`, `sleep`, `players`) stay in the
    pack. Bonus: collapses the command list's current 3-way duplication (pack `COMMANDS`,
    `chat-bot.py` `COMMAND_CATALOG`, README table) into one source of truth. Still needs one
    final pack restart to install the dispatcher, then future command changes are hot edits.
