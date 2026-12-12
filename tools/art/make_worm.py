"""The Void Worm mount (premium). Made by hand from picked candidates, then calibrated and
animated like any mount: body.png is the toothy grin it rides with, dash.png the mouth thrown
wide open (RiderView shows it while dashing). Inputs are in art/_work (see recipes.json)."""
import json
import gen_cosmetics as g

r = json.load(open(g.RECIPES, encoding="utf-8"))
rec = [m for m in r["mount"] if m["id"] == "void_worm"][0]
gen = g.Gen(r, True, "mount/void_worm", False)  # force, only, dry
body = g.load(g.WORK / "worm_grin_701.png")
dash = g.load(g.WORK / "worm_half_685.png")
dx, dy = g.best_offset(dash, body, radius=6)
dash = g.shift(dash, dx, dy)
d = g.OUT / "mount" / "void_worm"
d.mkdir(parents=True, exist_ok=True)
saddle = gen.calibrate(body)
gen.save_item("mount", "void_worm", {"name": rec["name"], "saddle_offset": saddle, "dash_frame": "dash.png",
                                     "recipe": rec}, {"body.png": body, "dash.png": dash})
gen.gallop()


def clean_splash() -> None:
    """The animator adds white splash/dust around a slithering body. Teeth are the only white
    on the worm and are small specks, so white clusters over 12 px and white below the teeth
    line are dropped."""
    body = g.load(d / "body.png")
    bp = body.load()
    low = max(y for y in range(128) for x in range(70, 128) if bp[x, y][3] > 8 and min(bp[x, y][:3]) > 180)
    white = lambda c: c[3] > 8 and min(c[:3]) > 140
    for i in range(8):
        f = g.load(d / f"run_{i}.png")
        px = f.load()
        seen = set()
        for y in range(128):
            for x in range(128):
                if (x, y) in seen or not white(px[x, y]):
                    continue
                comp, st = [(x, y)], [(x, y)]
                seen.add((x, y))
                while st:
                    cx, cy = st.pop()
                    for nx, ny in ((cx + 1, cy), (cx - 1, cy), (cx, cy + 1), (cx, cy - 1)):
                        if 0 <= nx < 128 and 0 <= ny < 128 and (nx, ny) not in seen and white(px[nx, ny]):
                            seen.add((nx, ny))
                            comp.append((nx, ny))
                            st.append((nx, ny))
                if len(comp) > 12 or y > low + 2:
                    for p in comp:
                        px[p] = (0, 0, 0, 0)
        g.keep_major(g.clean(f), frac=0.15).save(d / f"run_{i}.png")


clean_splash()
