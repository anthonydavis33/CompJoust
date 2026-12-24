"""Animated emotes, made from the game's own cosmetics art: no generation credits.

Writes art/emotes/<id>.png: frames side by side, each SIZE x SIZE, FRAME_MS apart (PhraseView
draws them). Add one: write a function returning its frames, add it to EMOTES here and to
Phrases.EMOTES (net/phrases.gd) at the END of the list.
Run:  python tools/art/make_emotes.py [preview.png]
"""
import math
import sys
from pathlib import Path
from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parents[2]
ART = ROOT / "art" / "cosmetics"
SIZE = 48
INK = (12, 10, 18, 255)
RED = (120, 20, 40, 255)
BLUE, PALE = (70, 160, 255, 255), (205, 238, 255, 255)
GOLD, WHITE = (255, 205, 70, 255), (255, 255, 255, 255)


def cut(path, box=None):
    """A part of a cosmetic, trimmed. Box is in the 128 px canvas."""
    im = Image.open(ART / path).convert("RGBA")
    if box:
        im = im.crop(box)
    im = im.crop(im.getbbox())
    for x in range(im.width):  # close the outline where the neck was cut
        if im.getpixel((x, im.height - 1))[3]:
            im.putpixel((x, im.height - 1), INK)
    return im


def frame():
    return Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))


def put(f, im, x, y):
    f.paste(im, (round(x), round(y)), im)


def tint(im, col, k):
    """Towards `col` by k, keeping the shape and the black outline."""
    out = im.copy()
    px = out.load()
    for y in range(out.height):
        for x in range(out.width):
            r, g, b, a = px[x, y]
            if a and r + g + b > 90:
                px[x, y] = tuple(round(c + (t - c) * k) for c, t in zip((r, g, b), col)) + (a,)
    return out


def drop(d, x, y, big=True):
    """A tear with a dark edge."""
    if big:
        d.polygon([(x, y - 2), (x - 2, y + 1), (x - 1, y + 3), (x + 1, y + 3), (x + 2, y + 1)], fill=INK)
        d.rectangle([x - 1, y, x + 1, y + 2], fill=BLUE)
    d.point([(x, y), (x, y + 1)], fill=PALE if big else BLUE)


def laugh():
    """The Void Worm: its mouth opens with each HA. The row between its teeth is repeated."""
    head = cut("mount/void_worm/body.png", HEAD["worm"])
    split = MOUTH
    top, jaw = head.crop((0, 0, head.width, split)), head.crop((0, split, head.width, head.height))
    row = head.crop((0, split, head.width, split + 1))
    for x in range(12, row.width):  # behind the lip: throat, no teeth
        if row.getpixel((x, 0))[3]:
            row.putpixel((x, 0), RED if 14 < x < row.width - 6 else INK)
    out = []
    for i in range(10):
        gap = [0, 2, 5, 3, 0, 0, 2, 5, 3, 0][i]
        f = frame()
        x, y = 1, SIZE - head.height - 1
        put(f, jaw, x, y + split)
        for k in range(gap):
            put(f, row, x, y + split - 1 - k)
        put(f, top, x, y - gap)
        if gap > 2:  # laughter lines
            d = ImageDraw.Draw(f)
            for k in range(3):
                d.line([(SIZE - 5, 10 + k * 6), (SIZE - 2, 7 + k * 7)], fill=GOLD, width=2)
        out.append(f)
    return out


def cry():
    """The baby dragon, sobbing: eye shut, tears running into a puddle."""
    head = cut("mount/baby_dragon/body.png", HEAD["dragon"])
    ex, ey = EYE["dragon"]
    out = []
    for i in range(12):
        f = frame()
        x, y = 7 + (1 if i % 4 < 2 else 0), 5 + round(math.sin(i / 12 * math.tau))
        put(f, head, x, y)
        d = ImageDraw.Draw(f)
        skin = head.getpixel((ex - 4, ey + 1))
        d.rectangle([x + ex - 2, y + ey - 2, x + ex + 2, y + ey + 2], fill=skin)
        d.line([(x + ex - 2, y + ey), (x + ex, y + ey + 1), (x + ex + 2, y + ey)], fill=INK)
        w = 5 + abs(6 - i) // 2
        d.ellipse([28 - w, SIZE - 5, 28 + w, SIZE - 1], fill=BLUE, outline=INK)
        for k in range(3):
            fall = (i * 2 + k * 8) % 24  # 12 frames x 2 px: loops
            if y + ey + 3 + fall < SIZE - 5:
                drop(d, x + ex + (k - 1) * 2, y + ey + 3 + fall, k != 1 or fall > 4)
        out.append(f)
    return out


def rage():
    """The great helm: shaking, red hot, steam out of both sides."""
    head = cut("helmet/great_helm/helmet.png", HEAD["helm"])
    half = SIZE // 2  # the helmet is small: drawn at half size, doubled
    out = []
    for i in range(12):
        heat = 0.25 + 0.4 * (0.5 - 0.5 * math.cos(i / 12 * math.tau * 2))
        f = Image.new("RGBA", (half, half), (0, 0, 0, 0))
        x, y = (half - head.width) // 2 + i % 2, half - head.height - (i % 3 == 0)
        d = ImageDraw.Draw(f)
        for side in (-1, 1):  # puffs drift out and up, shrinking
            for k in range(2):
                age = (i + k * 6) % 12
                r = 2 - age // 5
                px, py = x + (0 if side < 0 else head.width) + side * (age // 4), y + 6 - age * 0.8
                d.ellipse([px - r, py - r, px + r, py + r], fill=(235, 235, 245, 255), outline=(120, 120, 140, 255))
        put(f, tint(head, (255, 50, 30), heat), x, y)
        vx, vy = EYE["helm"]
        d.line([(x + vx, y + vy), (x + vx + 5, y + vy)], fill=GOLD if i % 4 < 2 else (255, 120, 40, 255))
        # An angry mark over the brow.
        if i % 6 < 4:
            ax, ay = half // 2, 3
            for dx, dy in ((-3, -3), (3, -3), (-3, 3), (3, 3)):
                d.line([(ax + dx, ay + dy // 3), (ax + dx // 3, ay + dy // 3)], fill=(255, 60, 50, 255))
                d.line([(ax + dx // 3, ay + dy), (ax + dx // 3, ay + dy // 3)], fill=(255, 60, 50, 255))
        out.append(f.resize((SIZE, SIZE), Image.NEAREST))
    return out


def shock():
    """The griffin: jumps, eye popping, with a big !"""
    head = cut("mount/griffin/body.png", HEAD["griffin"])
    ex, ey = EYE["griffin"]
    head.paste((0, 0, 0, 0), (0, 14, 4, head.height))  # a corner of the saddle
    out = []
    for i in range(12):
        up = [6, 10, 15, 17, 15, 12, 10, 10, 10, 10, 10, 8][i]
        f = frame()
        x, y = 3 + (i % 2 if 2 < i < 10 else 0), SIZE - head.height - up
        put(f, head, x, y)
        d = ImageDraw.Draw(f)
        if i > 0:
            d.ellipse([x + ex - 3, y + ey - 3, x + ex + 3, y + ey + 3], fill=WHITE, outline=INK)
            d.rectangle([x + ex, y + ey, x + ex + 1, y + ey + 1], fill=INK)
        if i > 1:
            mx, my = SIZE - 6, 3 + (i % 2)
            d.rectangle([mx - 2, my - 1, mx + 3, my + 10], fill=INK)
            d.rectangle([mx - 2, my + 11, mx + 3, my + 16], fill=INK)
            d.rectangle([mx - 1, my, mx + 2, my + 9], fill=GOLD)
            d.rectangle([mx - 1, my + 12, mx + 2, my + 15], fill=GOLD)
        out.append(f)
    return out


# Where each head is on its 128 px canvas, and its eye (the helmet: its slit) in the trimmed cut.
HEAD = {"worm": (66, 50, 107, 94), "dragon": (67, 43, 100, 69), "helm": (60, 15, 85, 36), "griffin": (71, 38, 104, 61)}
EYE = {"dragon": (21, 15), "helm": (9, 8), "griffin": (19, 8)}
MOUTH = 27  # the worm: rows down to the gap between its teeth
EMOTES = {"laugh": laugh, "cry": cry, "rage": rage, "shock": shock}


def main():
    out = ROOT / "art" / "emotes"
    out.mkdir(exist_ok=True)
    rows = []
    for name, make in EMOTES.items():
        fs = make()
        strip = Image.new("RGBA", (SIZE * len(fs), SIZE), (0, 0, 0, 0))
        for i, f in enumerate(fs):
            strip.paste(f, (i * SIZE, 0))
        strip.save(out / f"{name}.png")
        rows.append(strip)
    if len(sys.argv) > 1:
        sheet = Image.new("RGB", (SIZE * 12, SIZE * len(rows)), (235, 235, 245))
        for i, s in enumerate(rows):
            sheet.paste(s, (0, i * SIZE), s)
        sheet.resize((sheet.width * 4, sheet.height * 4), 0).save(sys.argv[1])


if __name__ == "__main__":
    main()
