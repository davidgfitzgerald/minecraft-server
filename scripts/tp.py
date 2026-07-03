#!/usr/bin/env python3
"""Mount-aware teleport: tp a player — and whatever they're riding — in one go.

Bedrock has no "is riding" selector, so this can't ask; it probes instead:

  1. Attempt to tp the single nearest entity within 2 blocks of the player
     (excluding players/items/projectiles). While mounted, that's the mount —
     and tp'ing a mount carries its rider, keeping them in the saddle.
  2. Check whether the PLAYER arrived at the target. If yes, they were riding
     it — done. If the selector matched nothing (on foot, nothing near), fall
     through to a plain tp.
  3. If something moved but the player didn't, we flung an innocent bystander
     (a mob that happened to stand close). Send it back where it was, then
     plain-tp the player.

Works for anything rideable — horse, donkey, mule, camel, boat, minecart,
strider, pig, llama — with no type whitelist to maintain.

    python3 scripts/tp.py <player> <x y z | target-gamertag>

Relative coords (~) skip the mount probe (arrival can't be verified) and do a
plain tp. Runs on the HOST (needs docker). Stdlib only — no deps, any python3.
"""
import re
import sys
import time

from online_players import _logs_since, _now, _send, position_of

# never fling players, drops, or projectiles; everything else is verify-and-undo safe
EXCLUDE = "type=!player,type=!item,type=!xp_orb,type=!arrow"


def _clean(name: str) -> str:
    return re.sub(r'[^A-Za-z0-9 _.-]', "", name)[:32].strip()


def _run_logged(cmd: str):
    """Send a command and return the log window that contains its reply."""
    since = _now()
    if not _send(cmd):
        return None
    time.sleep(0.6)
    return _logs_since(since)


def _die(msg: str):
    print(msg)
    sys.exit(1)


def main():
    if len(sys.argv) < 3:
        _die('usage: tp.py <player> <x y z | target-gamertag>')
    player = _clean(sys.argv[1])
    tparts = " ".join(sys.argv[2:]).split()  # accept "x y z" as one arg or three
    if not player:
        _die("❌ bad player name")

    r0 = position_of(player)
    if r0 is None:
        _die(f"❌ {player} isn't online (or the server is down)")
    _dim0, pos0 = r0

    # relative coords: we can't verify arrival, so no mount probe — plain tp
    if any("~" in t for t in tparts):
        _send(f'tp "{player}" {" ".join(tparts)}')
        print(f'→ ✨ sent {player} to {" ".join(tparts)} (relative coords: plain tp, dismounts)')
        return

    def _num(s):
        try:
            return float(s)
        except ValueError:
            return None

    coords = [_num(t) for t in tparts] if len(tparts) == 3 else [None]
    if all(c is not None for c in coords):
        tdim, tpos, tstr = None, coords, " ".join(tparts)
    else:
        target = _clean(" ".join(tparts))
        rt = position_of(target)
        if rt is None:
            _die(f"❌ {target} isn't online (or the server is down) — coords work offline")
        tdim, tpos = rt
        tstr = f'"{target}"'

    # probe: tp the nearest mount candidate; its rider (if that's what it is) comes along
    blob = _run_logged(f'execute as "{player}" at @s run tp @e[r=2,c=1,{EXCLUDE}] {tstr}')
    if blob is None:
        _die("❌ server not reachable — is it up? try: just status")

    if "No targets matched" not in blob:
        # something got tp'd — did the player come along? (query twice: transient misses)
        r1 = position_of(player) or position_of(player)
        if r1:
            dim1, pos1 = r1
            near = max(abs(a - b) for a, b in zip(pos1, tpos)) < 6
            if near and (tdim is None or dim1 == tdim):
                print(f"→ 🐴 sent {player} to {tstr} — brought their ride along")
                return
        # bystander flung: send it back where it was, then tp the player plainly
        x0, y0, z0 = (round(v, 1) for v in pos0)
        if tdim is None:
            x, y, z = tpos
            _send(f'tp @e[x={x},y={y},z={z},r=4,c=1,{EXCLUDE}] {x0} {y0} {z0}')
        else:
            _send(f'execute as {tstr} at @s run tp @e[r=4,c=1,{EXCLUDE}] {x0} {y0} {z0}')

    _send(f'tp "{player}" {tstr}')
    print(f"→ ✨ sent {player} to {tstr}")


if __name__ == "__main__":
    main()
