"""Pixel art for the arsenal (sim v8), drawn in code: no generation credits.

Writes into art/arsenal/:
  axe.png, sword.png, chakram.png   held weapons, pointing right like the lance sprites, at the rider
                       layers' scale (2 art px per game px). arsenal.json gives each one's
                       grip pixel (where the rider's hand holds it; the swing pivots there).
  icon_<name>.png      20x20 icons at game scale: weapons (lance, axe, sword), abilities
                       (blink, shrink, shield) and pickups (speed, ward).

Style matches the lance cosmetics: 1 px black outline, three-tone shading, no anti-aliasing.
Run:  python tools/art/make_arsenal.py
"""
import json
import math
import os

from PIL import Image, ImageDraw

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
OUT = os.path.join(ROOT, "art", "arsenal")

BLACK = (0, 0, 0, 255)
WOOD = [(193, 119, 63, 255), (152, 85, 33, 255), (117, 51, 28, 255)]
LEATHER = [(120, 72, 52, 255), (88, 50, 38, 255), (60, 34, 28, 255)]
STEEL = [(236, 240, 248, 255), (186, 192, 206, 255), (132, 138, 156, 255), (92, 96, 112, 255)]
GOLD = [(255, 226, 120, 255), (232, 176, 52, 255), (168, 110, 30, 255)]
BONE = [(250, 244, 222, 255), (222, 210, 176, 255), (170, 152, 118, 255), (118, 102, 78, 255)]
VOID = [(206, 140, 255, 255), (98, 40, 170, 255), (52, 18, 96, 255), (24, 8, 44, 255)]

# Materials: (handle, wrap, blade 4 tones, trim 3 tones). Bone: ivory blade, bone handle with
# dark sinew wrap. Void: near-black handle, deep purple blade with a bright violet edge (and the
# "void" shader in game, like the shadow lance).
MATERIALS = {
    "iron": {"handle": WOOD, "wrap": LEATHER, "blade": STEEL, "trim": GOLD},
    "bone": {"handle": BONE[1:], "wrap": [(92, 70, 56, 255), (70, 52, 42, 255), (48, 34, 28, 255)],
             "blade": BONE, "trim": [BONE[0], BONE[2], BONE[3]]},
    "void": {"handle": [(70, 58, 92, 255), (44, 34, 62, 255), (26, 20, 40, 255)],
             "wrap": [(120, 60, 190, 255), (84, 36, 140, 255), (52, 20, 92, 255)],
             "blade": [VOID[0], VOID[1], VOID[2], VOID[3]], "trim": [VOID[0], VOID[1], VOID[2]]},
}
# Cosmetic items per weapon: id, name, material, premium, shader.
SKINS = [("iron", "Iron", "iron", False, ""), ("bone", "Bone", "bone", True, ""), ("void", "Void", "void", True, "void")]


def outline(im):
    """1 px black outline around every opaque pixel (8-neighbour), growing the canvas by 1."""
    w, h = im.size
    out = Image.new("RGBA", (w + 2, h + 2), (0, 0, 0, 0))
    out.paste(im, (1, 1))
    src = out.copy()
    px = src.load()
    op = out.load()
    for y in range(h + 2):
        for x in range(w + 2):
            if px[x, y][3] > 0:
                continue
            for dx in (-1, 0, 1):
                for dy in (-1, 0, 1):
                    xx, yy = x + dx, y + dy
                    if 0 <= xx < w + 2 and 0 <= yy < h + 2 and px[xx, yy][3] > 0:
                        op[x, y] = BLACK
                        break
                else:
                    continue
                break
    return out


def shaft(d, x0, x1, yc, cols):
    """A 3 px horizontal shaft: light top, mid, dark bottom."""
    d.line([(x0, yc - 1), (x1, yc - 1)], fill=cols[0])
    d.line([(x0, yc), (x1, yc)], fill=cols[1])
    d.line([(x0, yc + 1), (x1, yc + 1)], fill=cols[2])


def make_axe(m=None):
    """Shaft along +x; the blade hangs on the +y side, so when the rider holds the axe up and
    swings it forward (clockwise on screen), the cutting edge leads."""
    m = m or MATERIALS["iron"]
    STEEL, WOOD, LEATHER = m["blade"], m["handle"], m["wrap"]
    w, h = 48, 31
    im = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    d = ImageDraw.Draw(im)
    yc = 6
    shaft(d, 0, 45, yc, WOOD)
    shaft(d, 4, 11, yc, LEATHER)  # grip wrap
    for x in (5, 8):
        d.point((x, yc - 1), fill=LEATHER[2])
    # Concave cheeks flaring to a wide, curved edge: the classic bearded axe.
    blade = [(35, 8), (42, 8), (42, 14), (44, 19), (47, 23), (47, 26), (44, 29), (38, 30), (32, 29),
             (28, 27), (28, 25), (32, 21), (35, 15)]
    d.polygon(blade, fill=STEEL[1])
    d.polygon([(36, 9), (41, 9), (41, 14), (38, 17), (36, 14)], fill=STEEL[2])  # cheek shade
    d.polygon([(28, 26), (32, 28), (38, 29), (44, 28), (47, 25), (47, 26), (44, 30), (38, 30), (32, 30), (28, 27)],
              fill=STEEL[0])  # bright cutting edge
    d.rectangle([34, 2, 42, 10], fill=STEEL[2])  # socket over the shaft
    d.line([(34, 3), (43, 3)], fill=STEEL[1])
    d.polygon([(37, 2), (39, 0), (40, 2)], fill=STEEL[3])  # small top spike
    if m is MATERIALS["bone"]:  # a jawbone blade: teeth along the edge, a socket hole
        for x in (31, 35, 39, 43):
            d.point((x, 29), fill=BONE[3])
        d.point((38, 13), fill=BONE[3])
        d.point((39, 13), fill=BONE[3])
    if m is MATERIALS["void"]:  # cracks of light through the blade
        d.line([(33, 22), (37, 19), (40, 23), (44, 21)], fill=VOID[0])
    return outline(im), [7, yc + 1]


def make_sword(m=None):
    m = m or MATERIALS["iron"]
    STEEL, LEATHER, GOLD = m["blade"], m["wrap"], m["trim"]
    w, h = 48, 11
    im = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    d = ImageDraw.Draw(im)
    yc = 5
    d.rectangle([0, yc - 2, 2, yc + 2], fill=GOLD[1])  # pommel
    d.point((1, yc - 1), fill=GOLD[0])
    shaft(d, 3, 9, yc, LEATHER)  # grip
    d.rectangle([10, 0, 12, h - 1], fill=GOLD[1])  # crossguard
    d.line([(10, 0), (10, h - 1)], fill=GOLD[0])
    d.line([(12, 0), (12, h - 1)], fill=GOLD[2])
    # Blade: 4 px, a fuller down the middle, tapering to a point.
    d.polygon([(13, yc - 2), (42, yc - 2), (47, yc), (42, yc + 2), (13, yc + 2)], fill=STEEL[1])
    d.line([(13, yc - 2), (42, yc - 2)], fill=STEEL[0])
    d.line([(13, yc + 2), (42, yc + 2)], fill=STEEL[2])
    d.line([(14, yc), (38, yc)], fill=STEEL[2])  # fuller
    d.line([(43, yc - 1), (46, yc)], fill=STEEL[0])
    if m is MATERIALS["bone"]:  # notched, serrated bone edge
        for x in range(16, 41, 4):
            d.point((x, yc + 2), fill=(0, 0, 0, 0))
            d.point((x, yc - 2), fill=STEEL[2])
    if m is MATERIALS["void"]:  # a glowing core instead of a fuller
        d.line([(14, yc), (40, yc)], fill=VOID[0])
    return outline(im), [7, yc + 1]


def make_chakram(m=None):
    """A bladed ring, 28 px across with its outline = the sim's 14 game px box. Held by the
    ring's near side; in flight it spins about its centre."""
    m = m or MATERIALS["iron"]
    blade, wrap, trim = m["blade"], m["wrap"], m["trim"]
    n = 26
    im = Image.new("RGBA", (n, n), (0, 0, 0, 0))
    px = im.load()
    c = (n - 1) / 2.0
    for y in range(n):
        for x in range(n):
            dx, dy = x - c, y - c
            r = math.hypot(dx, dy)
            a = math.atan2(dy, dx)
            # Six curved teeth: the outer radius ramps up, then drops.
            k = ((a / (2 * math.pi)) * 6) % 1.0
            outer = 10.2 + 2.8 * k
            if r > outer or r < 6.0:
                continue
            if r > outer - 1.6:
                col = blade[0]  # bright cutting edge
            elif r < 7.2:
                col = trim[1] if dy < 0 else trim[2]  # inner rim
            else:
                col = blade[1] if dx + dy < 2 else blade[2]
            px[x, y] = col
    d = ImageDraw.Draw(im)
    d.rectangle([2, 10, 6, 15], fill=wrap[1])  # the wrapped grip
    d.line([(2, 10), (6, 10)], fill=wrap[0])
    d.line([(2, 13), (6, 13)], fill=wrap[2])
    return outline(im), [5, 14]


# ---------------------------------------------------------------- icons (20x20, game scale)

def icon_canvas():
    im = Image.new("RGBA", (18, 18), (0, 0, 0, 0))
    return im, ImageDraw.Draw(im)


def diag(d, x0, y0, n, col, width=1):
    """A 45-degree line from (x0, y0) going up-right for n px."""
    for i in range(n):
        for k in range(width):
            d.point((x0 + i + k, y0 - i), fill=col)


def icon_lance():
    im, d = icon_canvas()
    diag(d, 1, 16, 15, WOOD[1], 2)
    diag(d, 1, 16, 15, WOOD[0])
    d.polygon([(13, 2), (17, 0), (15, 4)], fill=STEEL[1])
    d.rectangle([1, 14, 3, 16], fill=WOOD[2])
    return outline(im)


def icon_axe():
    im, d = icon_canvas()
    diag(d, 1, 16, 13, WOOD[1], 2)
    d.polygon([(8, 4), (13, 0), (17, 3), (17, 7), (14, 10), (11, 8)], fill=STEEL[1])
    d.polygon([(13, 1), (16, 3), (16, 6)], fill=STEEL[0])
    return outline(im)


def icon_chakram():
    im, _ = icon_canvas()
    px = im.load()
    for y in range(18):
        for x in range(18):
            dx, dy = x - 8.5, y - 8.5
            r = math.hypot(dx, dy)
            k = ((math.atan2(dy, dx) / (2 * math.pi)) * 6) % 1.0
            outer = 6.8 + 2.0 * k
            if 4.0 <= r <= outer:
                px[x, y] = STEEL[0] if r > outer - 1.3 else (GOLD[1] if r < 5.0 else STEEL[1])
    return outline(im)


def icon_sword():
    im, d = icon_canvas()
    diag(d, 5, 12, 12, STEEL[1], 2)
    diag(d, 5, 12, 12, STEEL[0])
    d.line([(2, 10), (7, 15)], fill=GOLD[1])  # crossguard
    d.line([(2, 15), (4, 13)], fill=LEATHER[0])
    d.point((1, 16), fill=GOLD[0])
    return outline(im)


def icon_blink():
    im, d = icon_canvas()
    vio = [(214, 170, 255, 255), (156, 92, 232, 255), (96, 46, 160, 255)]
    for i, x in enumerate((1, 5, 9)):
        r = 1 + i // 2
        d.ellipse([x, 9 - r, x + r * 2, 9 + r], fill=vio[2 - i if i < 3 else 0])
    d.polygon([(11, 3), (17, 9), (11, 15)], fill=vio[0])
    d.polygon([(12, 6), (15, 9), (12, 12)], fill=(255, 255, 255, 255))
    return outline(im)


def icon_shrink():
    im, d = icon_canvas()
    grn = [(170, 255, 170, 255), (80, 200, 110, 255), (40, 120, 70, 255)]
    d.rectangle([6, 6, 11, 11], fill=grn[1])
    d.rectangle([6, 6, 11, 7], fill=grn[0])
    for (x, y, dx, dy) in ((0, 0, 1, 1), (17, 0, -1, 1), (0, 17, 1, -1), (17, 17, -1, -1)):
        for i in range(4):
            d.point((x + dx * i, y + dy * i), fill=(255, 255, 255, 255))
        d.point((x + dx * 3, y + dy * 2), fill=(255, 255, 255, 255))
        d.point((x + dx * 2, y + dy * 3), fill=(255, 255, 255, 255))
    return outline(im)


def shield_shape(d, cols, x0=2, y0=1):
    pts = [(x0, y0), (x0 + 13, y0), (x0 + 13, y0 + 8), (x0 + 10, y0 + 13), (x0 + 6, y0 + 15),
           (x0 + 3, y0 + 13), (x0, y0 + 8)]
    d.polygon(pts, fill=cols[1])
    d.polygon([(x0 + 1, y0 + 1), (x0 + 6, y0 + 1), (x0 + 6, y0 + 14), (x0 + 3, y0 + 12), (x0 + 1, y0 + 8)], fill=cols[0])
    d.line([(x0, y0), (x0 + 13, y0)], fill=cols[2])


def icon_shield():
    im, d = icon_canvas()
    shield_shape(d, [(150, 205, 255, 255), (70, 140, 230, 255), (220, 230, 245, 255)])
    d.line([(9, 4), (9, 12)], fill=(220, 230, 245, 255))
    return outline(im)


def icon_ward():
    """The temporary shield pickup reads as health: green, with a white plus."""
    im, d = icon_canvas()
    shield_shape(d, [(150, 240, 150, 255), (60, 190, 90, 255), (210, 255, 210, 255)])
    d.rectangle([7, 4, 10, 12], fill=(255, 255, 255, 255))
    d.rectangle([5, 6, 12, 9], fill=(255, 255, 255, 255))
    return outline(im)


def icon_dash():
    """The dash: a chevron with speed lines behind it (white / pale blue)."""
    im, d = icon_canvas()
    pale = (170, 220, 255, 255)
    for y, x0 in ((4, 1), (9, 0), (14, 1)):
        d.line([(x0, y), (x0 + 5, y)], fill=pale)
    d.polygon([(7, 2), (12, 2), (17, 9), (12, 16), (7, 16), (12, 9)], fill=(255, 255, 255, 255))
    d.line([(12, 3), (16, 9)], fill=pale)
    return outline(im)


def icon_speed():
    im, d = icon_canvas()
    bolt = [(10, 0), (3, 10), (8, 10), (6, 17), (14, 6), (9, 6), (12, 0)]
    d.polygon(bolt, fill=(255, 220, 60, 255))
    d.polygon([(10, 1), (5, 9), (7, 9)], fill=(255, 250, 200, 255))
    return outline(im)


def main():
    os.makedirs(OUT, exist_ok=True)
    meta = {}
    for name, fn in (("axe", make_axe), ("sword", make_sword), ("chakram", make_chakram)):
        im, grip = fn()
        im.save(os.path.join(OUT, name + ".png"))  # the default (iron): icons, previews
        meta[name] = {"grip": grip, "size": list(im.size)}
        # Cosmetic skins: art/cosmetics/<axe|sword>/<id>/ like any other item.
        for sid, sname, mat, premium, shader in SKINS:
            d = os.path.join(ROOT, "art", "cosmetics", name, sid)
            os.makedirs(d, exist_ok=True)
            sim, sgrip = fn(MATERIALS[mat])
            sim.save(os.path.join(d, name + ".png"))
            with open(os.path.join(d, "item.json"), "w", encoding="utf-8") as f:
                json.dump({"name": "%s %s" % (sname, name.capitalize()), "grip": sgrip}, f, indent=2)
    for name, fn in (("lance", icon_lance), ("axe", icon_axe), ("sword", icon_sword), ("chakram", icon_chakram),
                     ("blink", icon_blink), ("shrink", icon_shrink), ("shield", icon_shield),
                     ("ward", icon_ward), ("speed", icon_speed), ("dash", icon_dash)):
        fn().save(os.path.join(OUT, "icon_%s.png" % name))
    with open(os.path.join(OUT, "arsenal.json"), "w", encoding="utf-8") as f:
        json.dump(meta, f, indent=2)
    _catalog()
    # Contact sheet for review (not used by the game).
    sheet = Image.new("RGBA", (420, 380), (30, 34, 60, 255))
    for row, (sid, *_r) in enumerate(SKINS):
        x = 4
        for name in ("axe", "sword", "chakram"):
            im = Image.open(os.path.join(ROOT, "art", "cosmetics", name, sid, name + ".png"))
            big = im.resize((im.width * 3, im.height * 3), Image.NEAREST)
            sheet.paste(big, (x, 4 + row * 100), big)
            x += im.width * 3 + 8
    x = 4
    for name in ("lance", "axe", "sword", "blink", "shrink", "shield", "ward", "speed"):
        im = Image.open(os.path.join(OUT, "icon_%s.png" % name)).resize((60, 60), Image.NEAREST)
        sheet.paste(im, (x, 310), im)
        x += 52
    sheet.save(os.path.join(ROOT, "art", "_work", "arsenal_sheet.png"))


def _catalog():
    """Put the skins into art/cosmetics/catalog.json (gen_cosmetics.py keeps them: it
    copies the "axe" / "sword" slots through when it rewrites the catalog)."""
    p = os.path.join(ROOT, "art", "cosmetics", "catalog.json")
    with open(p, encoding="utf-8") as f:
        cat = json.load(f)
    for name in ("axe", "sword", "chakram"):
        items = []
        for sid, sname, mat, premium, shader in SKINS:
            d = os.path.join(ROOT, "art", "cosmetics", name, sid)
            with open(os.path.join(d, "item.json"), encoding="utf-8") as f:
                it = json.load(f)
            if premium:
                it["premium"] = True
            if shader:
                it["shader"] = shader
            it["id"] = sid
            it["dir"] = "res://art/cosmetics/%s/%s/" % (name, sid)
            items.append(it)
        cat["slots"][name] = items
    with open(p, "w", encoding="utf-8", newline="\n") as f:
        f.write(json.dumps(cat, indent=1) + "\n")


if __name__ == "__main__":
    main()
