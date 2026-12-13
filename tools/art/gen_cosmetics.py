"""Generate CompJoust cosmetics with PixelLab from tools/art/recipes.json.

    python tools/art/gen_cosmetics.py                 # generate everything missing
    python tools/art/gen_cosmetics.py --only mount/griffin --force
    python tools/art/gen_cosmetics.py --sheet         # just rebuild art/_work/contact_sheet.png
    python tools/art/gen_cosmetics.py --dry-run       # list what would be generated

Needs PIXELLAB_API_TOKEN in the environment and Pillow. Outputs go to
art/cosmetics/<slot>/<id>/ with an item.json (name, anchors, recipe); intermediate
composites go to art/_work/ (git-ignored). Existing items are skipped unless --force.

How the layered rider works (see DESIGN.md "Cosmetics"):
  * Every rider-layer image is a 128x128 canvas at exactly 2 art px per game px; its centre
    (64,64) is the hitbox centre, the 32 px hitbox is art px 32..96, the ground line is y=96.
  * Mounts are wingless: body.png (standing) plus a looping gallop run_0..7.png with a
    per-frame "bob" the rider follows. Wings are their own slot: one near-side wing in four
    poses (fold/up/mid/down), drawn in front of the rider and again, darkened, behind the
    mount as the far wing.
  * Riders share one body: the canonical mount body is edited "add the base rider"; the
    rider layer is the difference. Other riders are restyles of that composite (same pose,
    checked by silhouette overlap), so every chest and helmet fits every rider.
  * Chest/helmet layers are differences of further edits of the canonical composite.
  * Other mounts get the same "add a rider" edit as a calibration pass; the offset that
    best aligns that rider with the canonical one is the mount's saddle_offset.
"""
from __future__ import annotations

import argparse
import json
import os
import sys
from pathlib import Path

from PIL import Image, ImageDraw

sys.path.insert(0, str(Path(__file__).parent))
import pl_client as pl  # noqa: E402

ROOT = Path(__file__).resolve().parents[2]
OUT = ROOT / "art" / "cosmetics"
WORK = ROOT / "art" / "_work"
RECIPES = Path(__file__).parent / "recipes.json"

HITBOX_GAME_PX = 32     # SimTunables.rider_w / rider_h in game px
ART_PER_GAME = 2        # Cosmetics.ART_SCALE = 1 / ART_PER_GAME
CANVAS = 128            # rider-layer canvas (art px); centre = hitbox centre
GROUND_LINE = CANVAS // 2 + HITBOX_GAME_PX * ART_PER_GAME // 2  # 96: hitbox bottom
MOUNT_GEN = 80          # pixen size for a winged mount (a bit over the 64 px hitbox)
LANCE_GEN = 80          # pixen size for a lance (~64 px long = 32 game px)
LANCE_MAX_H = 12        # art px: thicker lances hide the rider and read as clubs
LANCE_REACH = 9         # game px the lance tip sticks out past the hitbox (RiderView.LANCE_REACH)
LANCE_TIP_Y_SUB = -2176  # SimTunables.lance_tip_offset_y
LANCE_TIP_GAME = (HITBOX_GAME_PX // 2 + LANCE_REACH, LANCE_TIP_Y_SUB / 256)  # (hw + reach, tip y) in game px
LANCE_TIP_ART = (CANVAS // 2 + LANCE_TIP_GAME[0] * ART_PER_GAME, round(CANVAS // 2 + LANCE_TIP_GAME[1] * ART_PER_GAME))
GUIDE_LEN = 64          # art px: the guide lance drawn into the base composite
HAND_BAND = 2           # rows above/below the guide shaft that count as "on the lance"
MIN_WING_PX = 60        # a "remove the wings" edit that changes fewer pixels didn't work
MIN_RIDER_IOU = 0.8     # restyled riders must keep the base body's silhouette
CAL_SEED = 11           # seed for the "add the base rider" edit (canonical + calibration)
ARENA_W, ARENA_H = 640, 360
LEDGE_W = 140

log_spent = []


# ------------------------------------------------------------------ image helpers

def alpha_mask(img: Image.Image, thresh: int = 8) -> list[list[bool]]:
    a = img.split()[3].load()
    return [[a[x, y] > thresh for x in range(img.width)] for y in range(img.height)]


def clean(img: Image.Image, min_px: int = 5) -> Image.Image:
    """Drop isolated specks: 8-connected opaque components smaller than min_px."""
    w, h = img.size
    m = alpha_mask(img)
    seen = [[False] * w for _ in range(h)]
    out = img.copy()
    po = out.load()
    for y in range(h):
        for x in range(w):
            if not m[y][x] or seen[y][x]:
                continue
            comp, stack = [], [(x, y)]
            seen[y][x] = True
            while stack:
                cx, cy = stack.pop()
                comp.append((cx, cy))
                for dx in (-1, 0, 1):
                    for dy in (-1, 0, 1):
                        nx, ny = cx + dx, cy + dy
                        if 0 <= nx < w and 0 <= ny < h and m[ny][nx] and not seen[ny][nx]:
                            seen[ny][nx] = True
                            stack.append((nx, ny))
            if len(comp) < min_px:
                for cx, cy in comp:
                    po[cx, cy] = (0, 0, 0, 0)
    return out


def drop_body_colour(layer: Image.Image, base: Image.Image, near: int = 1, dist: int = 16) -> Image.Image:
    """Drop layer pixels that match the base image's colour within `near` px: the edit model
    re-drew a bit of the mount there (brown scraps at a wing's root), not part of the layer."""
    out = layer.copy()
    lp, bp = out.load(), base.load()
    w, h = out.size
    for y in range(h):
        for x in range(w):
            c = lp[x, y]
            if c[3] <= 8:
                continue
            for yy in range(max(0, y - near), min(h, y + near + 1)):
                hit = False
                for xx in range(max(0, x - near), min(w, x + near + 1)):
                    b = bp[xx, yy]
                    if b[3] > 8 and abs(b[0] - c[0]) + abs(b[1] - c[1]) + abs(b[2] - c[2]) < dist:
                        hit = True
                        break
                if hit:
                    lp[x, y] = (0, 0, 0, 0)
                    break
    return out


def keep_major(img: Image.Image, frac: float = 0.25) -> Image.Image:
    """Keep only opaque components at least `frac` the size of the largest one (drops stray
    fragments such as a stick the edit model drew in the rider's hand)."""
    w, h = img.size
    m = alpha_mask(img)
    seen = [[False] * w for _ in range(h)]
    comps = []
    for y in range(h):
        for x in range(w):
            if not m[y][x] or seen[y][x]:
                continue
            comp, stack = [], [(x, y)]
            seen[y][x] = True
            while stack:
                cx, cy = stack.pop()
                comp.append((cx, cy))
                for dx in (-1, 0, 1):
                    for dy in (-1, 0, 1):
                        nx, ny = cx + dx, cy + dy
                        if 0 <= nx < w and 0 <= ny < h and m[ny][nx] and not seen[ny][nx]:
                            seen[ny][nx] = True
                            stack.append((nx, ny))
            comps.append(comp)
    if not comps:
        return img
    big = max(len(c) for c in comps)
    out = img.copy()
    po = out.load()
    for c in comps:
        if len(c) < big * frac:
            for cx, cy in c:
                po[cx, cy] = (0, 0, 0, 0)
    return out


def largest_component_bbox(img: Image.Image) -> tuple[int, int, int, int] | None:
    w, h = img.size
    m = alpha_mask(img)
    seen = [[False] * w for _ in range(h)]
    best = None
    for y in range(h):
        for x in range(w):
            if not m[y][x] or seen[y][x]:
                continue
            xs, ys, stack = [], [], [(x, y)]
            seen[y][x] = True
            while stack:
                cx, cy = stack.pop()
                xs.append(cx)
                ys.append(cy)
                for dx, dy in ((1, 0), (-1, 0), (0, 1), (0, -1), (1, 1), (-1, -1), (1, -1), (-1, 1)):
                    nx, ny = cx + dx, cy + dy
                    if 0 <= nx < w and 0 <= ny < h and m[ny][nx] and not seen[ny][nx]:
                        seen[ny][nx] = True
                        stack.append((nx, ny))
            if best is None or len(xs) > best[0]:
                best = (len(xs), (min(xs), min(ys), max(xs) + 1, max(ys) + 1))
    return best[1] if best else None


def diff_layer(before: Image.Image, after: Image.Image, thresh: int = 60) -> Image.Image:
    """Pixels of `after` that differ noticeably from `before` (the added layer)."""
    out = Image.new("RGBA", after.size, (0, 0, 0, 0))
    pa, pb, po = before.load(), after.load(), out.load()
    for y in range(after.height):
        for x in range(after.width):
            p, q = pa[x, y], pb[x, y]
            if q[3] > 8 and sum(abs(p[i] - q[i]) for i in range(4)) > thresh:
                po[x, y] = q
    return keep_major(clean(out))


def best_offset(ref: Image.Image, other: Image.Image, radius: int = 8,
                rows: tuple[int, int] | None = None) -> tuple[int, int]:
    """(dx, dy) such that `other` shifted by it best overlaps `ref` (alpha IoU).
    Draw a layer made for `ref`'s position at -offset... we return the shift that moves
    `ref` content onto `other`: other(x, y) ~ ref(x - dx, y - dy)."""
    ma, mb = alpha_mask(ref), alpha_mask(other)
    h, w = len(ma), len(ma[0])
    y0, y1 = rows if rows else (0, h)
    pts_a = [(x, y) for y in range(y0, y1) for x in range(w) if ma[y][x]]
    nb = sum(1 for y in range(h) for x in range(w) if mb[y][x])
    best, best_s = (0, 0), -1.0
    for dy in range(-radius, radius + 1):
        for dx in range(-radius, radius + 1):
            hit = 0
            for x, y in pts_a:
                X, Y = x + dx, y + dy
                if 0 <= X < w and 0 <= Y < h and mb[Y][X]:
                    hit += 1
            s = hit / max(1, len(pts_a) + nb - hit)
            if s > best_s or (s == best_s and abs(dx) + abs(dy) < abs(best[0]) + abs(best[1])):
                best, best_s = (dx, dy), s
    return best


def shift(img: Image.Image, dx: int, dy: int) -> Image.Image:
    out = Image.new("RGBA", img.size, (0, 0, 0, 0))
    out.alpha_composite(img, (max(dx, 0), max(dy, 0)), (max(-dx, 0), max(-dy, 0)))
    return out


def place_in_template(img: Image.Image) -> Image.Image:
    """Crop to content and place on the template canvas: centred x, feet on GROUND_LINE."""
    bb = img.getbbox()
    spr = img.crop(bb)
    c = Image.new("RGBA", (CANVAS, CANVAS), (0, 0, 0, 0))
    c.alpha_composite(spr, (CANVAS // 2 - spr.width // 2, GROUND_LINE - spr.height))
    return c


SIDE_PROFILE_SLACK = {"flap": 0.15, "glide": 0.06}  # raised wings add symmetry legitimately


def alpha_iou(a: Image.Image, b: Image.Image) -> float:
    ma, mb = alpha_mask(a), alpha_mask(b)
    inter = union = 0
    for y in range(a.height):
        for x in range(a.width):
            inter += ma[y][x] and mb[y][x]
            union += ma[y][x] or mb[y][x]
    return inter / union if union else 0.0


def guide_lance(body: Image.Image) -> Image.Image:
    """`body` with a plain lance at the exact spot RiderView pins every lance skin, so the
    generated rider grips it. Only the hand that wraps the shaft is kept from it."""
    im = body.copy()
    d = ImageDraw.Draw(im)
    tx, ty = LANCE_TIP_ART
    x0 = tx - GUIDE_LEN + 1
    d.rectangle((x0, ty - 2, tx - 6, ty + 2), fill=(40, 26, 18, 255))      # outline
    d.rectangle((x0 + 1, ty - 1, tx - 7, ty + 1), fill=(150, 104, 58, 255))  # wood
    d.line((x0 + 1, ty - 1, tx - 7, ty - 1), fill=(190, 140, 84, 255))
    d.polygon([(tx - 7, ty - 3), (tx, ty), (tx - 7, ty + 3)], fill=(40, 40, 48, 255))
    d.polygon([(tx - 6, ty - 1), (tx - 1, ty), (tx - 6, ty + 1)], fill=(210, 214, 222, 255))
    return im


def lean(rider: Image.Image, rows_per_px: int) -> Image.Image:
    """Shear the rider's upper body forward: each row above the lance line moves right one
    px per `rows_per_px` rows. The image editor won't lean a rider without rounding his back;
    a shear keeps the back straight by construction (user: "straight back, just leaning")."""
    if rows_per_px <= 0:
        return rider
    ty = LANCE_TIP_ART[1]
    out = Image.new("RGBA", rider.size, (0, 0, 0, 0))
    for y in range(rider.height):
        out.paste(rider.crop((0, y, rider.width, y + 1)), (round(max(0, ty - 1 - y) / rows_per_px), y))
    return out


def band_rows() -> tuple[int, int]:
    ty = LANCE_TIP_ART[1]
    return ty - 2 - HAND_BAND, ty + 2 + HAND_BAND


def split_hand(layer: Image.Image, extent: tuple[int, int]) -> tuple[Image.Image, Image.Image]:
    """(layer without the lance band, the part of it on the lance band inside the rider's
    x extent = the gripping hand, drawn over the lance). Band pixels outside the extent
    are lance redraws by the edit and are dropped."""
    y0, y1 = band_rows()
    main = layer.copy()
    hand = Image.new("RGBA", layer.size, (0, 0, 0, 0))
    px, mp, hp = layer.load(), main.load(), hand.load()
    for y in range(max(0, y0), min(layer.height, y1 + 1)):
        for x in range(layer.width):
            if px[x, y][3] <= 8:
                continue
            mp[x, y] = (0, 0, 0, 0)
            if extent[0] <= x <= extent[1]:
                hp[x, y] = px[x, y]
    return main, hand


def rider_extent(rider: Image.Image) -> tuple[int, int]:
    """x range of the rider just above and below the lance band (where the hand can be)."""
    y0, y1 = band_rows()
    m = alpha_mask(rider)
    xs = [x for y in list(range(y0 - 4, y0)) + list(range(y1 + 1, y1 + 5)) for x in range(rider.width) if m[y][x]]
    return (min(xs) - 1, max(xs) + 1) if xs else (0, -1)


def dilate(mask: list[list[bool]], r: int) -> list[list[bool]]:
    h, w = len(mask), len(mask[0])
    out = [[False] * w for _ in range(h)]
    for y in range(h):
        for x in range(w):
            if mask[y][x]:
                for yy in range(max(0, y - r), min(h, y + r + 1)):
                    for xx in range(max(0, x - r), min(w, x + r + 1)):
                        out[yy][xx] = True
    return out


def solid_piece(before: Image.Image, after: Image.Image, region: list[list[bool]]) -> Image.Image:
    """An armor piece as a solid shape: the pixels the edit changed, with gaps closed and
    holes filled, taken from `after`. A plain diff leaves holes where the armor colour is
    close to the shirt under it (steel highlights over a white tunic); on another rider the
    shirt shows through (the red Squire under a breastplate). Filled pixels must lie in
    `region` (the rider), so mount pixels enclosed by the armor never join it."""
    m = alpha_mask(clean(diff_layer(before, after)))
    h, w = len(m), len(m[0])
    # close: dilate 1 then erode 1
    d = dilate(m, 1)
    c = [[d[y][x] and all(d[yy][xx] for yy in range(max(0, y - 1), min(h, y + 2))
                          for xx in range(max(0, x - 1), min(w, x + 2))) or m[y][x]
          for x in range(w)] for y in range(h)]
    # fill holes: anything not reachable from the border through empty pixels
    outside = [[False] * w for _ in range(h)]
    stack = [(x, y) for x in range(w) for y in (0, h - 1)] + [(x, y) for y in range(h) for x in (0, w - 1)]
    while stack:
        x, y = stack.pop()
        if 0 <= x < w and 0 <= y < h and not outside[y][x] and not c[y][x]:
            outside[y][x] = True
            stack += [(x + 1, y), (x - 1, y), (x, y + 1), (x, y - 1)]
    out = Image.new("RGBA", after.size, (0, 0, 0, 0))
    ap, op = after.load(), out.load()
    for y in range(h):
        for x in range(w):
            if not outside[y][x] and ap[x, y][3] > 8 and (m[y][x] or region[y][x]):
                op[x, y] = ap[x, y]
    return out


def mirror_symmetry(img: Image.Image) -> float:
    """Alpha IoU of the sprite (cropped to content) with its own mirror image.
    Side views of a mount score low; views facing the camera score high."""
    spr = img.crop(img.getbbox())
    a = alpha_mask(spr)
    w = spr.width
    both = either = 0
    for row in a:
        for x in range(w):
            p, q = row[x], row[w - 1 - x]
            both += p and q
            either += p or q
    return both / max(1, either)


def opaque_fraction(img: Image.Image) -> float:
    a = img.split()[3]
    return sum(1 for v in a.tobytes() if v > 8) / (img.width * img.height)


def surface_row(img: Image.Image) -> int:
    """Median first opaque row over the columns that have content (walkable top)."""
    m = alpha_mask(img)
    tops = []
    for x in range(img.width):
        for y in range(img.height):
            if m[y][x]:
                tops.append(y)
                break
    tops.sort()
    return tops[len(tops) // 2] if tops else 0


# ------------------------------------------------------------------ API wrappers

def pixen(desc: str, w: int, h: int, seed: int, no_bg: bool = True) -> Image.Image:
    body = {"description": desc, "image_size": {"width": w, "height": h}, "no_background": no_bg,
            "view": "side", "outline": "single color black outline", "detail": "medium detail", "seed": seed}
    if w <= 128:
        body["direction"] = "east"
    r = pl.post("/create-image-pixen", body)
    log_spent.append(("pixen", pl.usage_str(r)))
    return pl.b64_to_img(r["image"])


def edit(img: Image.Image, desc: str, seed: int) -> Image.Image:
    j = pl.post("/edit-image-pixen", {"image": pl.img_to_b64(img), "description": desc,
                                      "seed": seed, "no_background": True})
    res = pl.wait_job(j["background_job_id"])
    log_spent.append(("edit", pl.usage_str(j)))
    return pl.b64_to_img(res["image"])


def animate(first: Image.Image, action: str, n: int, last: Image.Image | None = None) -> list[Image.Image]:
    """Frames from PixelLab animate-with-text-v3 (first frame included)."""
    body = {"first_frame": pl.img_to_b64(first), "action": action, "frame_count": n, "no_background": True}
    if last is not None:
        body["last_frame"] = pl.img_to_b64(last)
    r = pl.wait_job(pl.post("/animate-with-text-v3", body)["background_job_id"])
    return [pl.b64_to_img(d).convert("RGBA") for d in r["images"]]


def vfx(desc: str, name: str) -> tuple[bytes, dict]:
    j = pl.post("/vfx", {"description": desc, "artist": "lite", "name": name})
    res = pl.wait_job(j["background_job_id"], every=6)
    log_spent.append(("vfx", f"{j.get('quoted_generations')} gen"))
    files = res["files"]
    png = next(u for k, u in files.items() if k.endswith(".png") and not k.endswith("-normals.png"))
    js = next(u for k, u in files.items() if k.endswith(".json"))
    return pl.download(png), json.loads(pl.download(js))


# ------------------------------------------------------------------ item builders

class Gen:
    def __init__(self, recipes: dict, force: bool, only: str | None, dry: bool):
        self.r = recipes
        self.force = force
        self.only = only
        self.dry = dry
        WORK.mkdir(parents=True, exist_ok=True)
        (WORK / ".gdignore").touch()  # keep Godot from importing scratch images

    def want(self, slot: str, iid: str) -> bool:
        if self.only and self.only not in (slot, f"{slot}/{iid}"):
            return False
        done = (OUT / slot / iid / "item.json").exists()
        if done and not self.force:
            return False
        if self.dry:
            print(f"would generate {slot}/{iid}")
            return False
        return True

    def save_item(self, slot: str, iid: str, meta: dict, images: dict[str, Image.Image]) -> None:
        d = OUT / slot / iid
        d.mkdir(parents=True, exist_ok=True)
        for name, im in images.items():
            im.save(d / name)
        (d / "item.json").write_text(json.dumps(meta, indent=2) + "\n")
        print(f"  saved {slot}/{iid}: {', '.join(images)}")

    def canonical(self, slot: str) -> dict:
        return next(i for i in self.r[slot] if i.get("canonical"))

    # -- canonical mount + canonical rider are produced together
    def base_composite(self) -> tuple[Image.Image, Image.Image]:
        """(canonical mount body, canonical mount body + base rider)."""
        m = self.canonical("mount")
        stand_p = OUT / "mount" / m["id"] / "body.png"
        comp_p = WORK / "base_composite.png"
        if not stand_p.exists():
            raise SystemExit("canonical mount missing: generate mount/" + m["id"] + " first")
        guide_p = WORK / "base_guide.png"
        if not comp_p.exists():
            print("  making base composite (canonical mount + guide lance + base rider)")
            body = Image.open(stand_p).convert("RGBA")
            guide = guide_lance(body)
            guide.save(guide_p)
            seed = self.r.get("base_rider_seed", CAL_SEED)
            comp = edit(guide, self.r["base_rider_desc"], seed)
            dx, dy = best_offset(comp, guide, radius=6)
            comp = shift(comp, dx, dy)
            comp.save(WORK / "base_unleaned.png")
            rider = lean(keep_major(clean(diff_layer(guide, comp))), self.r.get("base_rider_lean", 0))
            comp = guide.copy()
            comp.alpha_composite(rider)
            comp.save(comp_p)
        return Image.open(guide_p).convert("RGBA"), Image.open(comp_p).convert("RGBA")

    def unleaned(self) -> Image.Image:
        """The base composite before the lean shear. Restyles and armor are edits of this
        (the editor 'fixes' a sheared body), then get the same shear."""
        self.base_composite()
        return Image.open(WORK / "base_unleaned.png").convert("RGBA")

    def leaned(self, layer: Image.Image) -> Image.Image:
        return lean(layer, self.r.get("base_rider_lean", 0))

    def near_rider(self, layer: Image.Image) -> Image.Image:
        """Drop pixels further than 3 px from the base rider (stray bits the edit changed)."""
        m = dilate(alpha_mask(self.base_rider()), 3)
        out = layer.copy()
        px = out.load()
        for y in range(out.height):
            for x in range(out.width):
                if not m[y][x]:
                    px[x, y] = (0, 0, 0, 0)
        return out

    def base_rider(self) -> Image.Image:
        """The canonical rider layer (lance band included), for hand extents and wing tests."""
        guide, comp = self.base_composite()
        return keep_major(clean(diff_layer(guide, comp)))

    def rider_mask(self, saddle: list[int]) -> list[list[bool]]:
        return alpha_mask(shift(self.base_rider(), saddle[0], saddle[1]))

    # -- mounts: one wingless body plus a looping gallop
    def mounts(self) -> None:
        for it in self.r["mount"]:
            if not self.want("mount", it["id"]):
                continue
            print(f"mount/{it['id']}")
            body = clean(place_in_template(pixen(f"{it['desc']}, {self.r['style']}", MOUNT_GEN, MOUNT_GEN, it["seed"])))
            d = OUT / "mount" / it["id"]
            d.mkdir(parents=True, exist_ok=True)
            for f in d.glob("*.png"):
                f.unlink()
            if it.get("canonical"):
                body.save(d / "body.png")
                (WORK / "base_composite.png").unlink(missing_ok=True)
                saddle = [0, 0]
            else:
                saddle = self.calibrate(body)
            self.save_item("mount", it["id"], {"name": it["name"], "saddle_offset": saddle, "recipe": it}, {"body.png": body})

    def calibrate(self, body: Image.Image) -> list[int]:
        """Where the base rider sits on another mount: add him by the same edit and align."""
        g = guide_lance(body)
        cal = edit(g, self.r["base_rider_desc"], self.r.get("base_rider_seed", CAL_SEED))
        saddle = list(best_offset(self.base_rider(), keep_major(clean(diff_layer(g, cal)))))
        print(f"  saddle_offset {saddle}")
        return saddle

    def gallop(self) -> None:
        """Gallop loop for each mount (legs move on the ground and in the air): animate the
        standing body into a gallop, then ask for one stride that starts and ends on a
        mid-gallop frame so it loops. Frames are pinned horizontally to the body; their
        vertical motion is kept as "bob" (art px, per frame) so the rider rides along."""
        for it in self.r["mount"]:
            g = it.get("gallop") or self.r["gallop"]  # e.g. the Void Worm slithers
            d = OUT / "mount" / it["id"]
            if self.only and self.only not in ("mount", f"mount/{it['id']}", "gallop"):
                continue
            if not (d / "body.png").exists() or ((d / "run_0.png").exists() and not self.force):
                continue
            print(f"mount/{it['id']} gallop")
            body = load(d / "body.png")
            ramp = animate(body, g["start"], 8)
            mid = ramp[min(g["start_frame"], len(ramp) - 1)]
            loop = animate(mid, g["loop"], g["frames"], last=mid)[: g["frames"]]
            top = lambda im: im.crop((0, 0, CANVAS, GROUND_LINE - 14))  # body above the legs
            bob = []
            for i, f in enumerate(loop):
                f = clean(f)
                dx, dy = best_offset(top(f), top(body), radius=8)
                f = shift(f, dx, 0)
                bob.append(max(-4, min(4, -dy)))
                f.save(d / f"run_{i}.png")
            meta = json.loads((d / "item.json").read_text())
            meta.update({"run_frames": len(loop), "bob": bob})
            (d / "item.json").write_text(json.dumps(meta, indent=2) + "\n")
            print(f"  {len(loop)} frames, bob {bob}")

    # -- wings: their own slot, one near-side wing in four poses
    def wing_sets(self) -> None:
        """Each wing set is ONE wing (the near one) in four poses, made as edits of the
        canonical mount so its root sits on the mount's back. RiderView draws it twice: in
        front of the rider (near wing) and darkened, a little up and back, behind the mount
        (far wing)."""
        base = load(OUT / "mount" / self.canonical("mount")["id"] / "body.png")
        bm = alpha_mask(base)
        n_body = sum(v for row in bm for v in row)

        def layer_of(im: Image.Image) -> tuple[Image.Image, float]:
            fm = alpha_mask(im)
            erased = sum(1 for y in range(im.height) for x in range(im.width) if bm[y][x] and not fm[y][x]) / n_body
            return keep_major(clean(drop_body_colour(diff_layer(base, im), base), min_px=12), frac=0.6), erased

        for it in self.r["wings"]:
            if not self.want("wings", it["id"]):
                continue
            print(f"wings/{it['id']}")
            folded, fold = None, None
            for attempt in range(4):
                im = edit(base, it["add"], it["seed"] + attempt * 100)
                dx, dy = best_offset(im, base, radius=6)
                im = clean(shift(im, dx, dy))
                im.save(WORK / f"wing_{it['id']}_fold_{attempt}.png")
                w, erased = layer_of(im)
                n = sum(1 for v in w.split()[3].tobytes() if v > 8)
                print(f"  fold: {n} wing px, body erased {erased:.0%}")
                if n >= MIN_WING_PX and erased < 0.1:
                    folded, fold = im, w
                    break
            if folded is None:
                print("  FAILED: no wing added")
                continue
            imgs = {"fold.png": fold}
            for pose, prompt in self.r["wing_poses"].items():
                best, best_e = None, 9.0
                for attempt in range(3):
                    im = edit(folded, prompt, it["seed"] + 10 + attempt * 100)
                    dx, dy = best_offset(im, folded, radius=6)
                    im = clean(shift(im, dx, dy))
                    im.save(WORK / f"wing_{it['id']}_{pose}_{attempt}.png")
                    w, erased = layer_of(im)
                    n = sum(1 for v in w.split()[3].tobytes() if v > 8)
                    print(f"  {pose}: {n} wing px, body erased {erased:.0%}")
                    if n >= MIN_WING_PX and erased < best_e:
                        best, best_e = w, erased
                    if n >= MIN_WING_PX and erased < 0.08:
                        break
                imgs[f"{pose}.png"] = best if best is not None else fold
            self.save_item("wings", it["id"], {"name": it["name"], "recipe": it}, imgs)

    def riders(self) -> None:
        for it in self.r["rider"]:
            if not self.want("rider", it["id"]):
                continue
            print(f"rider/{it['id']}")
            body, comp = self.base_composite()  # body = mount + guide lance
            ref = self.base_rider()
            ext = rider_extent(ref)
            if it.get("canonical"):
                layer, head = ref, [0, 0]
            else:
                layer, best = None, -1.0
                for attempt in range(4):
                    src = self.unleaned()
                    c2 = edit(src, it["desc"], it["seed"] + attempt * 100)
                    dx, dy = best_offset(c2, src, radius=6)
                    c2 = shift(c2, dx, dy)
                    c2.save(WORK / f"rider_{it['id']}_{attempt}.png")
                    cand = self.leaned(keep_major(clean(diff_layer(body, c2))))
                    iou = alpha_iou(ref, cand)
                    print(f"  silhouette overlap with the base body {iou:.2f}")
                    if iou > best:
                        layer, best = cand, iou
                    if iou >= MIN_RIDER_IOU:
                        break
                head = [0, 0]  # same body by construction
            main, hand = split_hand(layer, ext)
            self.save_item("rider", it["id"], {"name": it["name"], "head_offset": head, "recipe": it},
                           {"rider.png": main, "hand.png": hand})

    def gear(self, slot: str) -> None:
        for it in self.r[slot]:
            if not self.want(slot, it["id"]):
                continue
            print(f"{slot}/{it['id']}")
            comp = self.unleaned()
            layer = None
            for attempt in range(3):
                after = edit(comp, it["desc"], it["seed"] + attempt * 100)
                dx, dy = best_offset(after, comp, radius=6)
                after = shift(after, dx, dy)
                after.save(WORK / f"{slot}_{it['id']}_{attempt}.png")
                region = dilate(alpha_mask(keep_major(clean(diff_layer(self.base_composite()[0], comp)))), 1)
                layer = self.near_rider(self.leaned(solid_piece(comp, after, region)))
                n = sum(1 for v in layer.split()[3].tobytes() if v > 8)
                if n >= 25:
                    break
                print(f"  only {n} px changed, retrying")
            main, hand = split_hand(layer, rider_extent(self.base_rider()))
            self.save_item(slot, it["id"], {"name": it["name"], "recipe": it}, {f"{slot}.png": main, f"{slot}_hand.png": hand})

    def fit_riders(self) -> None:
        """Restyled riders are trimmed to the shared body wherever armor goes: in each row,
        inside the x span any chest or helmet covers, pixels outside the base rider are
        removed. Otherwise a slightly wider tunic pokes out from under every chest piece
        (red pixels at the Squire's back). Hair outside the armor's span is kept."""
        base = dilate(alpha_mask(self.base_rider()), 0)
        near = dilate(base, 1)  # restyles stay within 1 px of the shared body everywhere
        span: dict[int, list[int]] = {}
        for slot in ("chest", "helmet"):
            for it in self.r[slot]:
                for f in (f"{slot}.png", f"{slot}_hand.png"):
                    p = OUT / slot / it["id"] / f
                    if not p.exists():
                        continue
                    m = alpha_mask(Image.open(p).convert("RGBA"))
                    for y, row in enumerate(m):
                        xs = [x for x, v in enumerate(row) if v]
                        if xs:
                            lo, hi = span.get(y, [10**6, -1])
                            span[y] = [min(lo, xs[0] - 1), max(hi, xs[-1] + 1)]
        for it in self.r["rider"]:
            d = OUT / "rider" / it["id"]
            if it.get("canonical") or not (d / "rider.png").exists():
                continue
            for f in ("rider.png", "hand.png"):
                im = Image.open(d / f).convert("RGBA")
                px = im.load()
                n = 0
                for y in range(im.height):  # anything the edit changed off the body (the
                    for x in range(im.width):  # Void Walker edit painted the horse black)
                        if px[x, y][3] > 8 and not near[y][x]:
                            px[x, y] = (0, 0, 0, 0)
                            n += 1
                for y, (lo, hi) in span.items():
                    for x in range(max(0, lo), min(im.width, hi + 1)):
                        if px[x, y][3] > 8 and not base[y][x]:
                            px[x, y] = (0, 0, 0, 0)
                            n += 1
                im.save(d / f)
                if n:
                    print(f"  rider/{it['id']} {f}: trimmed {n} px to the shared body under armor")

    def lances(self) -> None:
        for it in self.r["lance"]:
            if not self.want("lance", it["id"]):
                continue
            print(f"lance/{it['id']}")
            crop = None
            for attempt in range(4):
                im = pixen(it["desc"], LANCE_GEN, LANCE_GEN, it["seed"] + attempt * 100)
                im.save(WORK / f"lance_{it['id']}_{attempt}.png")
                if opaque_fraction(im) > 0.35:
                    print("  background not removed, retrying")
                    continue
                bb = largest_component_bbox(im)
                crop = clean(im).crop(bb)
                if crop.width >= 3.5 * crop.height and crop.height <= LANCE_MAX_H:
                    break
                print(f"  not a thin horizontal lance ({crop.size}), retrying")
                crop = None
            if crop is None:
                print("  FAILED: no usable lance; tweak the recipe")
                continue
            m = alpha_mask(crop)
            tip_x = crop.width - 1
            ys = [y for y in range(crop.height) if m[y][tip_x]]
            tip = [tip_x, (min(ys) + max(ys)) // 2]
            self.save_item("lance", it["id"], {"name": it["name"], "tip": tip, "recipe": it}, {"lance.png": crop})

    def procedural_art(self) -> None:
        """Sprites a procedural effect draws (recipe "art": file -> {size, seed, desc}), e.g. the
        Grave Grip death's bone hand or the Bone Trail's bone. Saved in the item's folder."""
        for slot in ("trail", "hit", "death", "dash"):
            for it in self.r.get(slot, []):
                if not it.get("art") or not self.want(slot, it["id"]):
                    continue
                d = OUT / slot / it["id"]
                d.mkdir(parents=True, exist_ok=True)
                for file, a in it["art"].items():
                    if (d / file).exists() and not self.force:
                        continue
                    print(f"{slot}/{it['id']} {file}")
                    im = pixen(f"{a['desc']}, {self.r['style']}", a["size"], a["size"], a["seed"])
                    im = keep_major(clean(im), frac=0.3)
                    im.crop(im.getbbox()).save(d / file)

    def effects(self, slot: str) -> None:
        for it in self.r[slot]:
            if it.get("procedural") or not self.want(slot, it["id"]):
                continue
            print(f"{slot}/{it['id']}")
            png, meta = vfx(it["desc"], f"cj_{slot}_{it['id']}")
            d = OUT / slot / it["id"]
            d.mkdir(parents=True, exist_ok=True)
            (d / "sheet.png").write_bytes(png)
            frames = []
            for f in meta["frames"]:
                fr = f["frame"]
                frames.append({"rect": [fr["x"], fr["y"], fr["w"], fr["h"]], "ms": f.get("duration", 63)})
            p = meta["frames"][0].get("pivot", {"x": 0.5, "y": 0.5})
            w, h = frames[0]["rect"][2], frames[0]["rect"][3]
            item = {"name": it["name"], "frames": frames, "pivot": [round(p["x"] * w), round(p["y"] * h)],
                    "recipe": it}
            if "ribbon" in it:  # movement-trail ribbon colours/style (TrailView)
                item["ribbon"] = it["ribbon"]
            (d / "item.json").write_text(json.dumps(item, indent=2) + "\n")
            print(f"  saved {slot}/{it['id']}: {len(frames)} frames {w}x{h}")

    def dashes(self) -> None:
        """Dash-trail ribbons: a horizontal streak (bright head on the right) that TrailView
        stretches from the dash start to the rider, plus a tint for the afterimages."""
        for it in self.r.get("dash", []):
            if it.get("procedural") or not self.want("dash", it["id"]):
                continue
            print(f"dash/{it['id']}")
            rib = None
            for attempt in range(3):
                im = pixen(it["desc"], 128, 32, it["seed"] + attempt * 100)
                im.save(WORK / f"dash_{it['id']}_{attempt}.png")
                if opaque_fraction(im) > 0.6:
                    print("  background not removed, retrying")
                    continue
                bb = im.getbbox()
                rib = clean(im).crop(bb) if bb else None
                if rib is not None and rib.width >= 3 * rib.height:
                    break
                print(f"  not a long horizontal streak ({rib.size if rib else None}), retrying")
                rib = None
            if rib is None:
                print("  FAILED: no usable ribbon; tweak the recipe")
                continue
            self.save_item("dash", it["id"], {"name": it["name"], "tint": it["tint"], "recipe": it},
                           {"ribbon.png": rib})

    def arena(self) -> None:
        for it in self.r["background"]:
            if self.want("background", it["id"]):
                print(f"background/{it['id']}")
                im = pixen(it["desc"], ARENA_W, ARENA_H, it["seed"], no_bg=False)
                # "post": tone a busy background down so it never competes with the riders.
                from PIL import ImageEnhance
                for k, cls in (("saturation", ImageEnhance.Color), ("contrast", ImageEnhance.Contrast),
                               ("brightness", ImageEnhance.Brightness)):
                    if k in it.get("post", {}):
                        im = cls(im.convert("RGB")).enhance(it["post"][k]).convert("RGBA")
                self.save_item("background", it["id"], {"name": it["name"], "recipe": it}, {"background.png": im})
        for it in self.r["ground"]:
            if self.want("ground", it["id"]):
                print(f"ground/{it['id']}")
                im = pixen(it["desc"], ARENA_W, 32, it["seed"], no_bg=True)
                self.save_item("ground", it["id"], {"name": it["name"], "surface_y": surface_row(im), "recipe": it},
                               {"ground.png": im})
        for it in self.r["platform"]:
            if self.want("platform", it["id"]):
                print(f"platform/{it['id']}")
                # "variants": one image per seed, so each ledge in the arena looks different.
                seeds = it.get("variants") or [it["seed"]]
                imgs, surf = {}, 0
                for k, seed in enumerate(seeds):
                    im = pixen(it["desc"], LEDGE_W, 36, seed, no_bg=True)
                    bb = im.getbbox()
                    im = clean(im.crop((0, bb[1], im.width, bb[3])))
                    imgs["platform.png" if k == 0 else f"platform_{k}.png"] = im
                    if k == 0:
                        surf = surface_row(im)
                    else:  # align every variant's walkable top row with the first one's
                        pad = surf - surface_row(im)
                        if pad != 0:
                            c = Image.new("RGBA", (im.width, im.height + abs(pad)), (0, 0, 0, 0))
                            c.alpha_composite(im, (0, max(0, pad)))
                            imgs[f"platform_{k}.png"] = c.crop((0, max(0, -pad), c.width, c.height))
                self.save_item("platform", it["id"], {"name": it["name"], "surface_y": surf,
                                                      "variants": len(seeds), "recipe": it}, imgs)

    def run(self) -> None:
        self.mounts()
        self.riders()
        self.gallop()
        self.wing_sets()
        self.gear("chest")
        self.gear("helmet")
        self.fit_riders()
        self.lances()
        self.procedural_art()
        for s in ("trail", "bounce", "hit", "death"):
            self.effects(s)
        self.dashes()
        self.arena()


# ------------------------------------------------------------------ contact sheet

def load(p: Path) -> Image.Image | None:
    return Image.open(p).convert("RGBA") if p.exists() else None


FAR_WING_OFFSET = (-3, -4)  # art px: the far wing peeks out a little up and back (RiderView)
FAR_WING_SHADE = 0.55        # the far wing is darker (in shadow behind the mount)
RIDER_BOB_MAX = 2            # art px: the rider follows the gallop bob this far, the lance stays put
WING_FOR = {"stand": "fold", "flap": "up", "glide": "mid", "down": "down"}


def shade(im: Image.Image, k: float) -> Image.Image:
    r, g, b, a = im.split()
    f = lambda v: int(v * k)
    return Image.merge("RGBA", (r.point(f), g.point(f), b.point(f), a))


def compose_rider(mount: str, rider: str, chest: str | None, helmet: str | None, lance: str | None,
                  frame: str = "stand", wings: str | None = None, run: int = 2) -> Image.Image:
    """Python mirror of RiderView's layering, for the contact sheet (facing right).
    frame: stand (body, folded wings) or flap / glide / down (gallop frame `run`)."""
    c = Image.new("RGBA", (CANVAS + 32, CANVAS), (0, 0, 0, 0))
    ox = 16
    mj = json.loads((OUT / "mount" / mount / "item.json").read_text())
    rj = json.loads((OUT / "rider" / rider / "item.json").read_text())
    sx, sy = mj["saddle_offset"]
    hx, hy = rj["head_offset"]
    body_p = OUT / "mount" / mount / "body.png"
    bob = 0
    if frame != "stand" and (OUT / "mount" / mount / f"run_{run}.png").exists():
        body_p = OUT / "mount" / mount / f"run_{run}.png"
        bob = mj.get("bob", [0] * 99)[run]
    rb = max(-RIDER_BOB_MAX, min(RIDER_BOB_MAX, bob))

    def put(p: Path, at: tuple[int, int], k: float = 1.0) -> None:
        im = load(p)
        if im is not None:
            c.alpha_composite(shade(im, k) if k != 1.0 else im, at)
    wp = OUT / "wings" / wings / f"{WING_FOR[frame]}.png" if wings else None
    if wp:
        put(wp, (ox + sx + FAR_WING_OFFSET[0], sy + bob + FAR_WING_OFFSET[1]), FAR_WING_SHADE)
    put(body_p, (ox, 0))
    put(OUT / "rider" / rider / "rider.png", (ox + sx, sy + rb))
    if chest:
        put(OUT / "chest" / chest / "chest.png", (ox + sx + hx, sy + hy + rb))
    if helmet:
        put(OUT / "helmet" / helmet / "helmet.png", (ox + sx + hx, sy + hy + rb))
    if lance:
        lj = json.loads((OUT / "lance" / lance / "item.json").read_text())
        li = load(OUT / "lance" / lance / "lance.png")
        # sim tip: x = hw + LANCE_REACH game px from centre, y = lance_tip_offset_y
        c.alpha_composite(li, (ox + LANCE_TIP_ART[0] - lj["tip"][0], LANCE_TIP_ART[1] - lj["tip"][1]))
    put(OUT / "rider" / rider / "hand.png", (ox + sx, sy + rb))
    if chest:
        put(OUT / "chest" / chest / "chest_hand.png", (ox + sx + hx, sy + hy + rb))
    if wp:
        put(wp, (ox + sx, sy + bob))  # near wing in front of everything
    return c


def contact_sheet() -> Path:
    S = 3
    rows: list[Image.Image] = []

    def row_of(images: list[tuple[str, Image.Image]], scale: int, bg=(70, 70, 92, 255)) -> Image.Image:
        cells = []
        for label, im in images:
            b = Image.new("RGBA", im.size, bg)
            b.alpha_composite(im)
            b = b.resize((im.width * scale, im.height * scale), Image.NEAREST)
            cell = Image.new("RGBA", (b.width, b.height + 12), (24, 24, 28, 255))
            cell.paste(b, (0, 12))
            ImageDraw.Draw(cell).text((2, 0), label, fill=(230, 230, 230, 255))
            cells.append(cell)
        w = sum(c.width + 6 for c in cells)
        h = max(c.height for c in cells) if cells else 1
        r = Image.new("RGBA", (max(w, 1), h), (24, 24, 28, 255))
        x = 0
        for c in cells:
            r.paste(c, (x, 0))
            x += c.width + 6
        return r

    ids = lambda slot: sorted(p.name for p in (OUT / slot).iterdir() if (p / "item.json").exists()) if (OUT / slot).exists() else []
    combos = []
    ws = ids("wings")
    for mi, m in enumerate(ids("mount")):
        for i, rd in enumerate(ids("rider")):
            ch = ids("chest")[(i + mi) % len(ids("chest"))] if ids("chest") else None
            he = ids("helmet")[(i + mi) % len(ids("helmet"))] if ids("helmet") else None
            la = ids("lance")[i % len(ids("lance"))] if ids("lance") else None
            w = ws[(i + mi) % len(ws)] if ws else None
            for fr in ("stand", "flap", "glide", "down"):
                combos.append((f"{m}/{rd}/{w} {fr}", compose_rider(m, rd, ch, he, la, fr, w)))
    for k in range(0, len(combos), 8):
        rows.append(row_of(combos[k:k + 8], S))
    parts = []
    for slot, fn in (("rider", "rider"), ("chest", "chest"), ("helmet", "helmet")):
        for i in ids(slot):
            parts.append((f"{slot}/{i}", load(OUT / slot / i / f"{fn}.png")))
    for i in ids("lance"):
        parts.append((f"lance/{i}", load(OUT / "lance" / i / "lance.png")))
    for i in ids("dash"):
        parts.append((f"dash/{i}", load(OUT / "dash" / i / "ribbon.png")))
    if parts:
        rows.append(row_of(parts, S))
    fx = []
    for slot in ("trail", "bounce", "hit", "death"):
        for i in ids(slot):
            meta = json.loads((OUT / slot / i / "item.json").read_text())
            sheet = load(OUT / slot / i / "sheet.png")
            n = len(meta["frames"])
            for k in (n // 4, n // 2):
                x, y, w, h = meta["frames"][k]["rect"]
                fx.append((f"{slot}/{i} f{k}", sheet.crop((x, y, x + w, y + h))))
    if fx:
        rows.append(row_of(fx, 2))
    for slot, fn in (("platform", "platform"), ("ground", "ground")):
        its = [(f"{slot}/{i}", load(OUT / slot / i / f"{fn}.png")) for i in ids(slot)]
        if its:
            rows.append(row_of(its, 2 if slot == "platform" else 1))
    bgs = [(f"background/{i}", load(OUT / "background" / i / "background.png").resize((320, 180), Image.NEAREST))
           for i in ids("background")]
    if bgs:
        rows.append(row_of(bgs, 1))
    W = max(r.width for r in rows) if rows else 10
    H = sum(r.height + 10 for r in rows) if rows else 10
    sheet = Image.new("RGBA", (W, H), (24, 24, 28, 255))
    y = 0
    for r in rows:
        sheet.paste(r, (0, y))
        y += r.height + 10
    WORK.mkdir(parents=True, exist_ok=True)
    out = WORK / "contact_sheet.png"
    sheet.save(out)
    return out


SLOT_FILES = {"mount": ["body.png"], "wings": ["fold.png", "up.png", "mid.png", "down.png"], "rider": ["rider.png"], "chest": ["chest.png"],
              "helmet": ["helmet.png"], "lance": ["lance.png"], "trail": ["sheet.png"], "dash": ["ribbon.png"], "bounce": ["sheet.png"],
              "hit": ["sheet.png"], "death": ["sheet.png"], "victory": [], "confetti": [], "background": ["background.png"],
              "ground": ["ground.png"], "platform": ["platform.png"]}


def write_catalog() -> Path:
    """art/cosmetics/catalog.json: what the game loads (no directory listing needed in exports).
    Items keep recipe order, so the canonical/default item of each slot comes first."""
    recipes = json.loads(RECIPES.read_text())
    cat = {"_doc": "Generated by tools/art/gen_cosmetics.py - do not edit by hand.", "slots": {}}
    for slot in SLOT_FILES:
        items = []
        for rec in recipes.get(slot, []):
            d = OUT / slot / rec["id"]
            if rec.get("procedural"):  # drawn in code (FxView / TrailView): no files
                meta = {"name": rec["name"]}
            elif not (d / "item.json").exists() or not all((d / f).exists() for f in SLOT_FILES[slot]):
                continue
            else:
                meta = json.loads((d / "item.json").read_text())
            meta.pop("recipe", None)
            for k in ("premium", "shader", "procedural", "hides_trail", "tint", "ambient", "focus", "floor", "grab"):
                if k in rec:
                    meta[k] = rec[k]
            meta["id"] = rec["id"]
            meta["dir"] = f"res://art/cosmetics/{slot}/{rec['id']}/"
            items.append(meta)
        cat["slots"][slot] = items
    # Slots drawn by tools/art/make_arsenal.py (axe, sword skins): carried over as they are.
    old = OUT / "catalog.json"
    if old.exists():
        for slot, items in json.loads(old.read_text()).get("slots", {}).items():
            if slot not in cat["slots"]:
                cat["slots"][slot] = items
    p = OUT / "catalog.json"
    OUT.mkdir(parents=True, exist_ok=True)
    p.write_text(json.dumps(cat, indent=1) + "\n")
    return p


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--only", help="slot or slot/id")
    ap.add_argument("--force", action="store_true")
    ap.add_argument("--dry-run", action="store_true")
    ap.add_argument("--sheet", action="store_true", help="only rebuild the contact sheet")
    a = ap.parse_args()
    if not a.sheet:
        recipes = json.loads(RECIPES.read_text())
        before = pl.balance()["subscription"]["generations"] if not a.dry_run else None
        g = Gen(recipes, a.force, a.only, a.dry_run)
        g.run()
        if before is not None:
            after = pl.balance()["subscription"]["generations"]
            print(f"generations used: {before - after:.1f}  (remaining {after:.1f})")
    print("catalog:", write_catalog())
    print("contact sheet:", contact_sheet())


if __name__ == "__main__":
    main()
