"""Death-floor grabbers: what rises out of each background's floor, and how it grips a held
rider from the side (PixelLab).

The user's direction (2026-12-12): the grab is like a skeleton hand round a candle: palm
against the rider, fingers wrapping across the front, tips curling round. Every background
gets its own grabber (bones: skeletal hand, magma: lava-rock hand, void: shadow hand, sea:
an anchor on a chain). A plain coloured pillar stands in for the rider while generating;
it is keyed out, so the rider shows through the gaps in game.

  python tools/art/make_grip.py open <theme> [seed ...]          # reach art candidates
  python tools/art/make_grip.py pickopen <theme> <seed>          # use that one
  python tools/art/make_grip.py pose <theme> [seed ...]          # grip end-pose candidates (4 per seed)
  python tools/art/make_grip.py anim <theme> <pose_<seed>_<k>> [seed]   # in-betweens to that pose
  python tools/art/make_grip.py save <theme> <pose_<seed>_<k>> <anim seed>
        # grab_open.png + grip_0..2.png into the background folder, geometry into recipes.json

Work files: build/grip/<theme>/. Token: env PIXELLAB_API_TOKEN (never printed).
"""
import json
import shutil
import sys
from pathlib import Path

from PIL import Image

sys.path.insert(0, str(Path(__file__).parent))
import pl_client as pl  # noqa: E402

ROOT = Path(__file__).resolve().parents[2]
RECIPES = ROOT / "tools/art/recipes.json"
SIZE = 128
OPEN_PX = 38.0  # in-game height of the reaching art
PILLAR_PX = 20.0  # in-game width the stand-in pillar is scaled to (the rider is 32)

THEMES = {
    "bones": {
        "bg": "aztec_necro", "pillar": "magenta",
        "open_from": ROOT / "art/cosmetics/death/bone_hand/hand_open.png",
        "style": "ivory skeleton bones, dark joints, single black outline, simple shading",
        "pose": ("side view: a giant skeletal bone hand rising from the bottom left grips a thick plain magenta "
                 "pillar from its left side, like a skeleton hand clutching a candle: the bony palm against the "
                 "pillar's left edge, four long bony fingers wrapping across the front of the pillar with gaps between "
                 "them, fingertips curling round its right edge, ivory bones, dark joints"),
        "action": ("the skeletal hand swings onto the magenta post and closes, its long bony fingers curling round "
                   "the front of the post to grip it from the side"),
    },
    "magma": {
        "bg": "dusk_peaks", "pillar": "magenta",
        "open": ("giant hand made of cracked black volcanic rock with glowing orange lava in the cracks, reaching "
                 "straight up out of lava, open palm facing the viewer, five thick rocky fingers spread wide, molten "
                 "lava dripping from it, wrist at the bottom, front view, game item, plain empty background"),
        "style": "black volcanic rock, glowing orange lava cracks, single black outline, simple shading",
        "pose": ("side view: a giant hand of cracked black volcanic rock with glowing orange lava cracks, rising from "
                 "the bottom left, grips a thick plain magenta pillar from its left side: rocky palm against the "
                 "pillar's left edge, thick fingers wrapping across the front of the pillar with gaps between them, "
                 "fingertips curling round its right edge, lava dripping"),
        "action": ("the lava rock hand swings onto the magenta post and closes, its thick glowing fingers curling "
                   "round the front of the post to grip it from the side"),
    },
    "void": {
        "bg": "deep_space", "pillar": "green",
        "open": ("giant ghostly void hand made of dark purple cosmic shadow with tiny white stars inside it and "
                 "glowing violet edges, reaching straight up, open palm facing the viewer, five long thin fingers "
                 "spread wide, wisps trailing off, wrist at the bottom, front view, game item, plain empty background"),
        "style": "dark purple cosmic shadow, tiny white stars inside, glowing violet rim, single dark outline",
        "pose": ("side view: a giant ghostly void hand of dark purple cosmic shadow with tiny stars inside and glowing "
                 "violet edges, rising from the bottom left, grips a thick plain bright green pillar from its left "
                 "side: palm against the pillar's left edge, long thin fingers wrapping across the front of the pillar "
                 "with gaps between them, fingertips curling round its right edge"),
        "action": ("the void hand swings onto the green post and closes, its long shadowy fingers curling round the "
                   "front of the post to grip it from the side"),
    },
    "sea": {
        "bg": "storm_sea", "pillar": "magenta",
        "open": ("a heavy rusty iron ship anchor rising straight up out of the sea on a thick iron chain, the anchor's "
                 "curved arms and sharp hooked flukes pointing up, barnacles and green seaweed on it, the chain hanging "
                 "down to the bottom edge, front view, game item, plain empty background"),
        "style": "rusty dark iron, barnacles, green seaweed, single black outline, simple shading",
        "pose": ("side view: a heavy rusty iron anchor chain rising from the bottom left wraps tightly round a thick "
                 "plain magenta pillar, coiling across the front of the pillar with gaps between the coils, and the "
                 "rusty anchor's hooked fluke bites into the pillar's right edge, barnacles and seaweed"),
        "action": ("the rusty anchor swings onto the magenta post, its chain whipping round the front of the post and "
                   "coiling tight while the anchor's hook catches it"),
    },
}
PILLAR_RGB = {"magenta": (255, 0, 255, 255), "green": (0, 255, 0, 255)}


def work(theme: str) -> Path:
    w = ROOT / "build/grip" / theme
    w.mkdir(parents=True, exist_ok=True)
    (ROOT / "build/grip/.gdignore").touch()
    return w


def is_pillar(p, kind: str) -> bool:
    r, g, b, a = p
    if a == 0:
        return False
    if kind == "green":
        return g - r > 60 and g - b > 40
    return r - g > 45 and b - g > 25


def key_pillar(img: Image.Image, kind: str) -> Image.Image:
    """The pillar (the rider stand-in) becomes transparent, and so does its dark outline:
    dark pixels touching the pillar but no light pixel of the subject."""
    img = img.convert("RGBA")
    w, h = img.size
    px = img.load()
    pil = [[is_pillar(px[x, y], kind) for x in range(w)] for y in range(h)]
    gone = [[pil[y][x] or px[x, y][3] == 0 for x in range(w)] for y in range(h)]

    def subject_light(x, y):
        r, g, b, a = px[x, y]
        return a > 0 and not pil[y][x] and r + g + b > 260

    for _ in range(3):  # outlines can be a few pixels thick
        drop = []
        for y in range(h):
            for x in range(w):
                if gone[y][x] or sum(px[x, y][:3]) > 150:
                    continue
                near_pillar = near_subject = False
                for dy in (-1, 0, 1):
                    for dx in (-1, 0, 1):
                        xx, yy = x + dx, y + dy
                        if 0 <= xx < w and 0 <= yy < h:
                            near_pillar |= pil[yy][xx]
                            near_subject |= subject_light(xx, yy)
                if near_pillar and not near_subject:
                    drop.append((x, y))
        for x, y in drop:
            gone[y][x] = True
            pil[y][x] = True
    for y in range(h):
        for x in range(w):
            if gone[y][x]:
                px[x, y] = (0, 0, 0, 0)
    return img


def crop_content(img: Image.Image) -> Image.Image:
    bb = img.getbbox()
    return img.crop(bb) if bb else img


# ------------------------------------------------------------------ steps

def gen_open(theme: str, seeds: list[int]) -> None:
    t = THEMES[theme]
    for sd in seeds:
        r = pl.post("/create-image-pixen", {
            "description": t["open"], "image_size": {"width": 96, "height": 96}, "no_background": True,
            "view": "side", "outline": "single color black outline", "detail": "medium detail", "seed": sd})
        crop_content(pl.b64_to_img(r["image"])).save(work(theme) / f"open_{sd}.png")
        print("open", theme, sd, pl.usage_str(r))


def trim_base(img: Image.Image) -> Image.Image:
    """Cut off anything spreading out under the wrist (a lava puddle, a patch of sea): the
    floor is drawn by the game. Cuts at the narrowest row in the bottom third, if the rows
    below it get much wider."""
    rows = _opaque_rows(img)
    h = img.height
    widths = [(max(r) - min(r) + 1) if r else 0 for r in rows]
    lo = int(h * 0.62)
    cut = min(range(lo, h), key=lambda y: (widths[y] if widths[y] else 9999, -y))
    if max(widths[cut:]) > widths[cut] * 1.6:
        img = crop_content(img.crop((0, 0, img.width, cut + 1)))
    return img


def pick_open(theme: str, seed: int, cut: int = -1) -> None:
    """`cut`: the wrist's last row, to cut by hand when trim_base picks the wrong row."""
    img = Image.open(work(theme) / f"open_{seed}.png").convert("RGBA")
    img = crop_content(img.crop((0, 0, img.width, cut + 1))) if cut >= 0 else trim_base(img)
    img.save(work(theme) / "open.png")


def open_art(theme: str) -> Image.Image:
    t = THEMES[theme]
    p = t.get("open_from") or work(theme) / "open.png"
    return Image.open(p).convert("RGBA")


def style_ref(theme: str) -> dict:
    c = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
    o = open_art(theme)
    o.thumbnail((SIZE, SIZE))
    c.alpha_composite(o, ((SIZE - o.width) // 2, SIZE - o.height))
    return {"image": pl.img_to_b64(c), "width": SIZE, "height": SIZE}


def pose(theme: str, seeds: list[int]) -> None:
    t = THEMES[theme]
    for sd in seeds:
        j = pl.post("/generate-with-style-v2", {
            "style_images": [style_ref(theme)], "description": t["pose"], "seed": sd, "no_background": True,
            "style_description": t["style"]})
        res = pl.wait_job(j["background_job_id"])
        imgs = res.get("images") or [res.get("image")]
        for k, im in enumerate(imgs):
            img = pl.b64_to_img(im)
            img.save(work(theme) / f"pose_{sd}_{k}_raw.png")
            key_pillar(img, t["pillar"]).save(work(theme) / f"pose_{sd}_{k}.png")
        print("pose", theme, sd, len(imgs), "images", pl.usage_str(j))


def start_frame(theme: str, end: Image.Image) -> Image.Image:
    """The reach art beside the end pose's own pillar, low on the left like the end pose."""
    kind = THEMES[theme]["pillar"]
    c = Image.new("RGBA", end.size, (0, 0, 0, 0))
    px, cp = end.load(), c.load()
    for y in range(end.height):
        for x in range(end.width):
            if is_pillar(px[x, y], kind):
                cp[x, y] = PILLAR_RGB[kind]
    o = open_art(theme)
    o.thumbnail((96, 96))
    c.alpha_composite(o, (0, end.height - o.height))
    return c


def anim(theme: str, pose_name: str, seed: int = 401) -> None:
    w = work(theme)
    end = Image.open(w / f"{pose_name}_raw.png").convert("RGBA")
    start = start_frame(theme, end)
    start.save(w / f"start_{pose_name}.png")
    size = {"width": SIZE, "height": SIZE}
    body = {"start_image": {"image": pl.img_to_b64(start), "size": size},
            "end_image": {"image": pl.img_to_b64(end), "size": size},
            "action": THEMES[theme]["action"], "image_size": size, "seed": seed, "no_background": True}
    j = pl.post("/interpolation-v2", body)
    r = pl.wait_job(j["background_job_id"])
    frames = [pl.b64_to_img(d) for d in (r.get("images") or [])]
    for i, f in enumerate(frames):
        f.save(w / f"anim_{pose_name}_{seed}_{i}_raw.png")
        key_pillar(f, THEMES[theme]["pillar"]).save(w / f"anim_{pose_name}_{seed}_{i}.png")
    print("anim", theme, pose_name, seed, len(frames), "frames", pl.usage_str(j))


# ------------------------------------------------------------------ measuring and saving

def _opaque_rows(img: Image.Image) -> list[list[int]]:
    px = img.load()
    return [[x for x in range(img.width) if px[x, y][3] > 0] for y in range(img.height)]


def measure(theme: str, pose_name: str, grips: list[Image.Image], open_img: Image.Image) -> dict:
    """Where everything is, so the game can place the art (see DeathFloor)."""
    kind = THEMES[theme]["pillar"]
    raw = Image.open(work(theme) / f"{pose_name}_raw.png").convert("RGBA")
    px = raw.load()
    cols = [x for x in range(raw.width) if sum(is_pillar(px[x, y], kind) for y in range(raw.height)) > raw.height // 4]
    p0, p1 = min(cols), max(cols)
    end = grips[-1]
    rows = _opaque_rows(end)
    band = [y for y, xs in enumerate(rows) if any(p0 <= x <= p1 for x in xs)]
    anchor = [(p0 + p1) / 2.0, (min(band) + max(band)) / 2.0]
    bottom = rows[-1]
    exit_x = (min(bottom) + max(bottom)) / 2.0 if bottom else 0.0
    # The forearm (or chain) line: centres of the opaque run nearest the exit, 16 rows up.
    up = rows[-17]
    near = [x for x in up if x < (p0 if p0 > 20 else SIZE // 2)] or up
    up_x = (min(near) + max(near)) / 2.0 if near else exit_x
    o_rows = _opaque_rows(open_img)
    ob = o_rows[-1]
    return {
        "anchor": anchor, "exit": [exit_x, SIZE - 1.0], "forearm": [exit_x - up_x, 16.0],
        "scale": round(PILLAR_PX / (p1 - p0 + 1), 3),
        "arm_w": round((max(bottom) - min(bottom) + 1) * PILLAR_PX / (p1 - p0 + 1), 1) if bottom else 10.0,
        "open_wrist": [(min(ob) + max(ob)) / 2.0, open_img.height - 2.0],
        "open_w": round((max(ob) - min(ob) + 1) * OPEN_PX / open_img.height, 1),
        "open_scale": round(OPEN_PX / open_img.height, 3),
    }


def save(theme: str, pose_name: str, anim_seed: int) -> None:
    t = THEMES[theme]
    w = work(theme)
    d = ROOT / "art/cosmetics/background" / t["bg"]
    src = [w / f"anim_{pose_name}_{anim_seed}_0.png", w / f"anim_{pose_name}_{anim_seed}_1.png", w / f"{pose_name}.png"]
    grips = [Image.open(f).convert("RGBA") for f in src]
    for i, g in enumerate(grips):
        g.save(d / f"grip_{i}.png")
    o = open_art(theme)
    o.save(d / "grab_open.png")
    geo = measure(theme, pose_name, grips, o)
    geo["source"] = f"{pose_name}, anim seed {anim_seed}"
    rec = json.loads(RECIPES.read_text())
    for b in rec["background"]:
        if b["id"] == t["bg"]:
            b["grab"] = geo
    RECIPES.write_text(json.dumps(rec, indent=2, ensure_ascii=False) + "\n")
    import gen_cosmetics
    gen_cosmetics.write_catalog()
    print("saved", theme, "->", t["bg"], geo)


def save_existing(theme: str, pose_dir: Path, pose_name: str, grip_files: list[Path]) -> None:
    """For art made before themes existed (the bone hand): copy it in and measure it."""
    w = work(theme)
    shutil.copy(pose_dir / f"{pose_name}_raw.png", w / f"{pose_name}_raw.png")
    for i, f in enumerate(grip_files):
        shutil.copy(f, w / f"grip_src_{i}.png")
    t = THEMES[theme]
    d = ROOT / "art/cosmetics/background" / t["bg"]
    grips = [Image.open(f).convert("RGBA") for f in grip_files]
    for i, g in enumerate(grips):
        g.save(d / f"grip_{i}.png")
    o = open_art(theme)
    o.save(d / "grab_open.png")
    geo = measure(theme, pose_name, grips, o)
    geo["source"] = f"{pose_name}, anim seed 401 (bone hand, 2026-12-12)"
    rec = json.loads(RECIPES.read_text())
    for b in rec["background"]:
        if b["id"] == t["bg"]:
            b["grab"] = geo
    RECIPES.write_text(json.dumps(rec, indent=2, ensure_ascii=False) + "\n")
    import gen_cosmetics
    gen_cosmetics.write_catalog()
    print("saved", theme, "->", t["bg"], geo)


if __name__ == "__main__":
    cmd, theme = sys.argv[1], sys.argv[2]
    rest = sys.argv[3:]
    if cmd == "open":
        gen_open(theme, [int(a) for a in rest] or [501, 502])
    elif cmd == "pickopen":
        pick_open(theme, int(rest[0]), int(rest[1]) if len(rest) > 1 else -1)  # magma: 502 76
    elif cmd == "pose":
        pose(theme, [int(a) for a in rest] or [311])
    elif cmd == "anim":
        anim(theme, rest[0], int(rest[1]) if len(rest) > 1 else 401)
    elif cmd == "save":
        save(theme, rest[0], int(rest[1]))
    elif cmd == "bones":  # one-off: bring the existing bone-hand art in
        bd = ROOT / "art/cosmetics/death/bone_hand"
        save_existing("bones", ROOT / "build/grip", "pose_311_3", [bd / f"grip_{i}.png" for i in range(3)])
