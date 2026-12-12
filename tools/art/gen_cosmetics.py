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
  * Mounts: a winged mount is generated, then edited "remove the wings"; that is body.png
    and the difference is the wings layer (wings_stand/flap/glide.png), drawn IN FRONT of the
    rider and lance. Air poses are edits of the winged stand frame that only move the wings.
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
LANCE_GEN = 96          # pixen size for a lance (~72 px long = 36 game px)
LANCE_MAX_H = 18        # art px: thicker lances hide the rider (readability)
LANCE_TIP_GAME = (HITBOX_GAME_PX // 2 + 6, -1366 / 256)  # RiderView: (hw + 6, lance_tip_offset_y) in game px
MIN_WING_PX = 60        # a "remove the wings" edit that changes fewer pixels didn't work
MIN_RIDER_IOU = 0.8     # restyled riders must keep the base body's silhouette
MAX_WING_COVER = 0.25   # a wing frame covering more of the rider than this is drawn behind it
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
        if not comp_p.exists():
            print("  making base composite (canonical mount + base rider)")
            body = Image.open(stand_p).convert("RGBA")
            comp = edit(body, self.r["base_rider_desc"], CAL_SEED)
            dx, dy = best_offset(comp, body, radius=6)
            shift(comp, dx, dy).save(comp_p)
        return Image.open(stand_p).convert("RGBA"), Image.open(comp_p).convert("RGBA")

    def pose(self, stand: Image.Image, it: dict, key: str) -> Image.Image:
        """One air pose as an edit of the stand frame. Must stay a side profile: front views
        are mirror-symmetric, so a pose much more symmetric than the stand frame is rejected
        (that was the 'mount turns to the camera when gliding' bug). Falls back to stand."""
        base_sym = mirror_symmetry(stand)
        for attempt in range(4):
            im = edit(stand, it[key], it["seed"] + (1 if key == "flap" else 2) + attempt * 100)
            dx, dy = best_offset(im, stand, radius=6)  # move frame onto the stand pose
            im = clean(shift(im, dx, dy))
            sym = mirror_symmetry(im)
            im.save(WORK / f"pose_{it['id']}_{key}_{attempt}.png")
            if sym <= base_sym + SIDE_PROFILE_SLACK[key]:
                return im
            print(f"  {key}: looks front-facing (symmetry {sym:.2f} vs stand {base_sym:.2f}), retrying")
        print(f"  {key}: FAILED to get a side profile; using the stand frame")
        return stand

    def wings(self, body: Image.Image, frame: Image.Image) -> Image.Image:
        """The wings in a winged frame: what differs from the wingless body."""
        return keep_major(clean(diff_layer(body, frame), min_px=12), frac=0.15)

    def dewing(self, winged: Image.Image, it: dict) -> Image.Image:
        """The mount without wings (edit), aligned to the winged frame."""
        for attempt in range(4):
            im = edit(winged, self.r["remove_wings"], it["seed"] + 7 + attempt * 100)
            dx, dy = best_offset(im, winged, radius=6)
            im = clean(shift(im, dx, dy))
            im.save(WORK / f"body_{it['id']}_{attempt}.png")
            n = sum(1 for v in self.wings(im, winged).split()[3].tobytes() if v > 8)
            if n >= MIN_WING_PX:
                return im
            print(f"  wings not removed ({n} px changed), retrying")
        raise SystemExit(f"mount/{it['id']}: could not remove the wings; tweak remove_wings")

    def wing_pose(self, winged: Image.Image, body: Image.Image, it: dict, key: str) -> Image.Image:
        """Wings layer for an air pose: an edit of the winged stand frame that may only move
        the wings. Rejected when it erases part of the body (the mount turned or moved) or
        when the 'wings' include the head (the edit redrew the head somewhere else)."""
        bb = body.getbbox()
        head_x = bb[2] - (bb[2] - bb[0]) // 4  # front quarter of the body: head and chest
        bm = alpha_mask(body)
        n_body = sum(v for row in bm for v in row)
        best, best_bad = None, 9.0
        for attempt in range(5):
            im = edit(winged, it[key], it["seed"] + (1 if key == "flap" else 2) + attempt * 100)
            dx, dy = best_offset(im, winged, radius=6)
            im = clean(shift(im, dx, dy))
            im.save(WORK / f"pose_{it['id']}_{key}_{attempt}.png")
            fm = alpha_mask(im)
            erased = sum(1 for y in range(im.height) for x in range(im.width) if bm[y][x] and not fm[y][x]) / max(1, n_body)
            w = self.wings(body, im)
            wm = alpha_mask(w)
            n_w = sum(v for row in wm for v in row)
            ahead = sum(1 for y in range(w.height) for x in range(head_x, w.width) if wm[y][x]) / max(1, n_w)
            bad = max(erased / 0.12, ahead / 0.08)  # < 1 passes
            print(f"  {key}: body erased {erased:.0%}, wings at the head {ahead:.0%}, {n_w} wing px")
            if n_w >= MIN_WING_PX and bad < best_bad:
                best, best_bad = w, bad
            if n_w >= MIN_WING_PX and bad < 1.0:
                return w
        print(f"  {key}: no clean pose; using the closest one (score {best_bad:.2f})")
        return best if best is not None else self.wings(body, winged)

    def frames_for(self, winged: Image.Image, body: Image.Image, it: dict) -> dict[str, Image.Image]:
        return {"body.png": body, "wings_stand.png": self.wings(body, winged),
                "wings_flap.png": self.wing_pose(winged, body, it, "flap"),
                "wings_glide.png": self.wing_pose(winged, body, it, "glide")}

    def redo_pose(self, key: str) -> None:
        """Regenerate one pose of existing mounts, keeping stand.png (and so every rider,
        chest and helmet alignment) unchanged."""
        for it in self.r["mount"]:
            if self.only and self.only not in ("mount", f"mount/{it['id']}"):
                continue
            d = OUT / "mount" / it["id"]
            if not (WORK / f"winged_{it['id']}.png").exists() or not (d / "body.png").exists():
                continue
            print(f"mount/{it['id']} {key}")
            winged = Image.open(WORK / f"winged_{it['id']}.png").convert("RGBA")
            body = Image.open(d / "body.png").convert("RGBA")
            self.wing_pose(winged, body, it, key).save(d / f"wings_{key}.png")

    def mounts(self) -> None:
        for it in self.r["mount"]:
            if not self.want("mount", it["id"]):
                continue
            print(f"mount/{it['id']}")
            winged = clean(place_in_template(pixen(f"{it['desc']}, {self.r['style']}", MOUNT_GEN, MOUNT_GEN, it["seed"])))
            winged.save(WORK / f"winged_{it['id']}.png")
            body = self.dewing(winged, it)
            if it.get("canonical"):
                (OUT / "mount" / it["id"]).mkdir(parents=True, exist_ok=True)
                body.save(OUT / "mount" / it["id"] / "body.png")
                (WORK / "base_composite.png").unlink(missing_ok=True)
                saddle = [0, 0]
            else:
                base_body, base_comp = self.base_composite()
                ref_rider = diff_layer(base_body, base_comp)
                cal = edit(body, self.r["base_rider_desc"], CAL_SEED)
                cal.save(WORK / f"calib_{it['id']}.png")
                saddle = list(best_offset(ref_rider, diff_layer(body, cal)))
                print(f"  saddle_offset {saddle}")
            imgs = self.frames_for(winged, body, it)
            self.save_item("mount", it["id"], {"name": it["name"], "saddle_offset": saddle, "recipe": it}, imgs)

    def riders(self) -> None:
        for it in self.r["rider"]:
            if not self.want("rider", it["id"]):
                continue
            print(f"rider/{it['id']}")
            body, comp = self.base_composite()
            ref = keep_major(clean(diff_layer(body, comp)))
            if it.get("canonical"):
                layer, head = ref, [0, 0]
            else:
                layer, best = None, -1.0
                for attempt in range(4):
                    c2 = edit(comp, it["desc"], it["seed"] + attempt * 100)
                    dx, dy = best_offset(c2, comp, radius=6)
                    c2 = shift(c2, dx, dy)
                    c2.save(WORK / f"rider_{it['id']}_{attempt}.png")
                    cand = keep_major(clean(diff_layer(body, c2)))
                    iou = alpha_iou(ref, cand)
                    print(f"  silhouette overlap with the base body {iou:.2f}")
                    if iou > best:
                        layer, best = cand, iou
                    if iou >= MIN_RIDER_IOU:
                        break
                head = [0, 0]  # same body by construction
            self.save_item("rider", it["id"], {"name": it["name"], "head_offset": head, "recipe": it},
                           {"rider.png": layer})

    def gear(self, slot: str) -> None:
        for it in self.r[slot]:
            if not self.want(slot, it["id"]):
                continue
            print(f"{slot}/{it['id']}")
            _, comp = self.base_composite()
            layer = None
            for attempt in range(3):
                after = edit(comp, it["desc"], it["seed"] + attempt * 100)
                after.save(WORK / f"{slot}_{it['id']}_{attempt}.png")
                layer = diff_layer(comp, after)
                n = sum(1 for v in layer.split()[3].tobytes() if v > 8)
                if n >= 25:
                    break
                print(f"  only {n} px changed, retrying")
            self.save_item(slot, it["id"], {"name": it["name"], "recipe": it}, {f"{slot}.png": layer})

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

    def effects(self, slot: str) -> None:
        for it in self.r[slot]:
            if not self.want(slot, it["id"]):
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
            if not self.want("dash", it["id"]):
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
                im = pixen(it["desc"], LEDGE_W, 36, it["seed"], no_bg=True)
                bb = im.getbbox()
                im = clean(im.crop((0, bb[1], im.width, bb[3])))
                self.save_item("platform", it["id"], {"name": it["name"], "surface_y": surface_row(im), "recipe": it},
                               {"platform.png": im})

    def run(self) -> None:
        self.mounts()
        self.riders()
        self.gear("chest")
        self.gear("helmet")
        self.lances()
        for s in ("trail", "bounce", "hit", "death"):
            self.effects(s)
        self.dashes()
        self.arena()


# ------------------------------------------------------------------ contact sheet

def load(p: Path) -> Image.Image | None:
    return Image.open(p).convert("RGBA") if p.exists() else None


def compose_rider(mount: str, rider: str, chest: str | None, helmet: str | None, lance: str | None,
                  frame: str = "stand") -> Image.Image:
    """Python mirror of RiderView's layering, for the contact sheet (facing right)."""
    c = Image.new("RGBA", (CANVAS + 32, CANVAS), (0, 0, 0, 0))
    ox = 16
    mj = json.loads((OUT / "mount" / mount / "item.json").read_text())
    rj = json.loads((OUT / "rider" / rider / "item.json").read_text())
    sx, sy = mj["saddle_offset"]
    hx, hy = rj["head_offset"]
    c.alpha_composite(load(OUT / "mount" / mount / "body.png"), (ox, 0))
    behind = frame in mj.get("wings_behind", ["flap"])
    if behind:
        c.alpha_composite(load(OUT / "mount" / mount / f"wings_{frame}.png"), (ox, 0))
    c.alpha_composite(load(OUT / "rider" / rider / "rider.png"), (ox + sx, sy))
    if chest:
        c.alpha_composite(load(OUT / "chest" / chest / "chest.png"), (ox + sx + hx, sy + hy))
    if helmet:
        c.alpha_composite(load(OUT / "helmet" / helmet / "helmet.png"), (ox + sx + hx, sy + hy))
    if lance:
        lj = json.loads((OUT / "lance" / lance / "item.json").read_text())
        li = load(OUT / "lance" / lance / "lance.png")
        # sim tip: x = hw + 6 game px from centre, y = lance_tip_offset_y (-4 game px)
        tip_art = (ox + CANVAS // 2 + LANCE_TIP_GAME[0] * ART_PER_GAME, CANVAS // 2 + LANCE_TIP_GAME[1] * ART_PER_GAME)
        c.alpha_composite(li, (tip_art[0] - lj["tip"][0], round(tip_art[1]) - lj["tip"][1]))
    if not behind:
        c.alpha_composite(load(OUT / "mount" / mount / f"wings_{frame}.png"), (ox, 0))  # wings in front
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
    for m in ids("mount"):
        for i, rd in enumerate(ids("rider")):
            ch = ids("chest")[i % len(ids("chest"))] if ids("chest") else None
            he = ids("helmet")[i % len(ids("helmet"))] if ids("helmet") else None
            la = ids("lance")[i % len(ids("lance"))] if ids("lance") else None
            for fr in ("stand", "flap", "glide"):
                combos.append((f"{m}/{rd} {fr}", compose_rider(m, rd, ch, he, la, fr)))
    if combos:
        rows.append(row_of(combos[:6], S))
        if len(combos) > 6:
            rows.append(row_of(combos[6:], S))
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


SLOT_FILES = {"mount": ["body.png", "wings_stand.png", "wings_flap.png", "wings_glide.png"], "rider": ["rider.png"], "chest": ["chest.png"],
              "helmet": ["helmet.png"], "lance": ["lance.png"], "trail": ["sheet.png"], "dash": ["ribbon.png"], "bounce": ["sheet.png"],
              "hit": ["sheet.png"], "death": ["sheet.png"], "background": ["background.png"],
              "ground": ["ground.png"], "platform": ["platform.png"]}


def set_wing_order() -> None:
    """Wings go in front of the rider (user decision) unless a frame would hide the rider:
    each mount's item.json gets "wings_behind", the frames that cover more than
    MAX_WING_COVER of the base rider (at that mount's saddle offset). RiderView reads it."""
    comp_p = WORK / "base_composite.png"
    mounts = OUT / "mount"
    if not comp_p.exists() or not mounts.exists():
        return
    recipes = json.loads(RECIPES.read_text())
    canon = next(m["id"] for m in recipes["mount"] if m.get("canonical"))
    rider = keep_major(clean(diff_layer(load(mounts / canon / "body.png"), load(comp_p))))
    for d in sorted(mounts.iterdir()):
        if not (d / "item.json").exists():
            continue
        meta = json.loads((d / "item.json").read_text())
        sx, sy = meta.get("saddle_offset", [0, 0])
        rm = alpha_mask(shift(rider, sx, sy))
        n_r = max(1, sum(v for row in rm for v in row))
        behind = []
        for fr in ("stand", "flap", "glide"):
            wm = alpha_mask(load(d / f"wings_{fr}.png"))
            cover = sum(1 for y in range(len(wm)) for x in range(len(wm[0])) if wm[y][x] and rm[y][x]) / n_r
            if cover > MAX_WING_COVER:
                behind.append(fr)
            print(f"  {d.name} wings_{fr}: covers {cover:.0%} of the rider" + (" -> behind" if cover > MAX_WING_COVER else ""))
        meta["wings_behind"] = behind
        (d / "item.json").write_text(json.dumps(meta, indent=2) + "\n")


def write_catalog() -> Path:
    """art/cosmetics/catalog.json: what the game loads (no directory listing needed in exports).
    Items keep recipe order, so the canonical/default item of each slot comes first."""
    recipes = json.loads(RECIPES.read_text())
    cat = {"_doc": "Generated by tools/art/gen_cosmetics.py - do not edit by hand.", "slots": {}}
    for slot in SLOT_FILES:
        items = []
        for rec in recipes.get(slot, []):
            d = OUT / slot / rec["id"]
            if not (d / "item.json").exists() or not all((d / f).exists() for f in SLOT_FILES[slot]):
                continue
            meta = json.loads((d / "item.json").read_text())
            meta.pop("recipe", None)
            meta["id"] = rec["id"]
            meta["dir"] = f"res://art/cosmetics/{slot}/{rec['id']}/"
            items.append(meta)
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
    ap.add_argument("--pose", choices=["flap", "glide"], help="regenerate only this pose of existing mounts")
    a = ap.parse_args()
    if not a.sheet:
        recipes = json.loads(RECIPES.read_text())
        before = pl.balance()["subscription"]["generations"] if not a.dry_run else None
        g = Gen(recipes, a.force, a.only, a.dry_run)
        g.redo_pose(a.pose) if a.pose else g.run()
        if before is not None:
            after = pl.balance()["subscription"]["generations"]
            print(f"generations used: {before - after:.1f}  (remaining {after:.1f})")
    set_wing_order()
    print("catalog:", write_catalog())
    print("contact sheet:", contact_sheet())


if __name__ == "__main__":
    main()
