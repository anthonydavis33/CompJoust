"""The Void Worm mount (premium). Made by hand from picked candidates, then calibrated and
animated like any mount: body.png is the toothy grin it rides with, dash.png the mouth thrown
wide open (RiderView shows it while dashing). Inputs are in art/_work (see recipes.json)."""
import json
import gen_cosmetics as g

r = json.load(open(g.RECIPES, encoding="utf-8"))
rec = [m for m in r["mount"] if m["id"] == "void_worm"][0]
gen = g.Gen(r, True, "mount/void_worm", False)  # force, only, dry
body = g.load(g.WORK / "worm_grin_701.png")
dash = g.load(g.WORK / "worm_wide_801.png")  # 685 edited to a gaping maw (user: open wider, like seed 601)
dx, dy = g.best_offset(dash, body, radius=6)
dash = g.shift(dash, dx, dy)
d = g.OUT / "mount" / "void_worm"
d.mkdir(parents=True, exist_ok=True)
saddle = gen.calibrate(body)
gen.save_item("mount", "void_worm", {"name": rec["name"], "saddle_offset": saddle, "dash_frame": "dash.png",
                                     "recipe": rec}, {"body.png": body, "dash.png": dash})



SLITHER_FRAMES = 8
SLITHER_AMP = 3.0      # art px of wave at the tail tip
SLITHER_WAVELEN = 40.0  # art px


def slither() -> None:
    """Slither loop made from the worm's own sprite (the AI animator, asked to slither,
    drew a walking creature with legs). Each column of pixels is shifted up/down by a wave
    that travels toward the tail: full height at the tail tip, none from the saddle forward,
    so the head, mouth and saddle never move. bob stays 0: the rider sits still."""
    from PIL import Image
    body = g.load(d / "body.png")
    bp = body.load()
    cols = [x for x in range(128) if any(bp[x, y][3] > 8 for y in range(128))]
    tail, head = min(cols), max(cols)
    still = tail + int((head - tail) * 0.55)  # from about the saddle forward nothing moves
    import math
    for i in range(SLITHER_FRAMES):
        f = Image.new("RGBA", body.size, (0, 0, 0, 0))
        fp = f.load()
        for x in range(128):
            k = max(0.0, (still - x) / max(1, still - tail))  # 1 at the tail tip, 0 at `still`
            dy = round(SLITHER_AMP * k * math.sin(2 * math.pi * (x / SLITHER_WAVELEN + i / SLITHER_FRAMES)))
            for y in range(128):
                c = bp[x, y]
                if c[3] > 8 and 0 <= y + dy < 128:
                    fp[x, y + dy] = c
        f.save(d / f"run_{i}.png")
    meta = json.loads((d / "item.json").read_text())
    meta.update({"run_frames": SLITHER_FRAMES, "bob": [0] * SLITHER_FRAMES})
    (d / "item.json").write_text(json.dumps(meta, indent=2) + "\n")


slither()
