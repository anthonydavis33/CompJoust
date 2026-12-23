"""Runs tools/kit_league.gd in parallel and adds the results up.

  python tools/league.py [matches per pairing per process, default 1] [key=value ...]
4 processes, 72 matches each per 1.
"""
import json
import os
import subprocess
import sys

GODOT = os.environ.get("GODOT") or os.path.expanduser(
    "~/Documents/Godot_v4.7.2-stable_win64.exe/Godot_v4.7.2-stable_win64_console.exe")
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
args = sys.argv[1:]
n = args.pop(0) if args and "=" not in args[0] else "1"
procs = [subprocess.Popen([GODOT, "--headless", "--path", ROOT, "-s", "tools/kit_league.gd", "--", n, "seed=%d" % k] + args,
                          stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, encoding="utf-8") for k in range(4)]


def add(a, b):
    return [add(x, y) for x, y in zip(a, b)] if isinstance(a, list) else a + b


total = None
for p in procs:
    out = p.communicate()[0]
    raw = [l for l in out.splitlines() if l.startswith("RAW ")]
    if not raw or "SCRIPT ERROR" in out:
        sys.exit("a league process failed:\n" + out[-2000:])
    r = json.loads(raw[0][4:])
    total = r if total is None else add(total, r)
games, ww, wg, vw, vg, aw, ag, hits, hazard, knock, ticks = total
pct = lambda a, b: "%3d%%" % round(100 * a / max(1, b))
names = ["lance", "axe", "chakram"]
print("%s  %d matches, %.0f s | " % (" ".join(args) or "current", games, ticks / 60 / games) +
      "  ".join("%s %s" % (names[i], pct(ww[i], wg[i])) for i in range(3)))
print("   lance-axe %s  chakram-lance %s  chakram-axe %s | blink/shrink/shield %s | hits %.1f hazard %.2f deflected %.2f" % (
    pct(vw[0][1], vg[0][1]), pct(vw[2][0], vg[2][0]), pct(vw[2][1], vg[2][1]),
    " ".join(pct(aw[i], ag[i]) for i in range(3)), hits / games, hazard / games, knock / games))
