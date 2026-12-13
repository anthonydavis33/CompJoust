"""App icon, Android adaptive icon layers and the boot splash, from the in-game rider.

    godot --path . --script res://tools/art/render_rider.gd -- build/icon   (renders the rider)
    python tools/art/make_icon.py

Writes art/brand/: icon.png (512, desktop/project icon), icon_192.png (Android legacy),
icon_fg_432.png and icon_bg_432.png (Android adaptive foreground/background),
splash.png (1280x720 boot splash), logo.png (the title on transparent, for later use),
discord_icon.png (512 server icon) and discord_banner.png (960x540 server banner).
The title is drawn in an original 5x7 pixel font (below), so no font files are involved.
"""
from __future__ import annotations

from pathlib import Path

from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parents[2]
SRC = ROOT / "build" / "icon"
OUT = ROOT / "art" / "brand"

GLYPHS = {  # 5x7, '#' = ink
    "A": [" ### ", "#   #", "#   #", "#####", "#   #", "#   #", "#   #"],
    "B": ["#### ", "#   #", "#   #", "#### ", "#   #", "#   #", "#### "],
    "C": [" ####", "#    ", "#    ", "#    ", "#    ", "#    ", " ####"],
    "E": ["#####", "#    ", "#    ", "#### ", "#    ", "#    ", "#####"],
    "F": ["#####", "#    ", "#    ", "#### ", "#    ", "#    ", "#    "],
    "G": [" ####", "#    ", "#    ", "#  ##", "#   #", "#   #", " ### "],
    "H": ["#   #", "#   #", "#   #", "#####", "#   #", "#   #", "#   #"],
    "I": ["#####", "  #  ", "  #  ", "  #  ", "  #  ", "  #  ", "#####"],
    "J": ["  ###", "   # ", "   # ", "   # ", "   # ", "#  # ", " ##  "],
    "L": ["#    ", "#    ", "#    ", "#    ", "#    ", "#    ", "#####"],
    "N": ["#   #", "##  #", "# # #", "#  ##", "#   #", "#   #", "#   #"],
    "O": [" ### ", "#   #", "#   #", "#   #", "#   #", "#   #", " ### "],
    "P": ["#### ", "#   #", "#   #", "#### ", "#    ", "#    ", "#    "],
    "R": ["#### ", "#   #", "#   #", "#### ", "# #  ", "#  # ", "#   #"],
    "S": [" ####", "#    ", "#    ", " ### ", "    #", "    #", "#### "],
    "T": ["#####", "  #  ", "  #  ", "  #  ", "  #  ", "  #  ", "  #  "],
    "W": ["#   #", "#   #", "#   #", "# # #", "# # #", "## ##", "#   #"],
    "Y": ["#   #", "#   #", " # # ", "  #  ", "  #  ", "  #  ", "  #  "],
    " ": ["   "] * 7,
}

GOLD_TOP = (255, 226, 120)
GOLD_BOT = (230, 140, 40)
INK = (24, 14, 30)


def text_mask(text: str) -> Image.Image:
    """1 px per font pixel, 1 px between letters."""
    w = sum(len(GLYPHS[c][0]) + 1 for c in text) - 1
    m = Image.new("L", (w, 7), 0)
    x = 0
    for c in text:
        g = GLYPHS[c]
        for y, row in enumerate(g):
            for i, ch in enumerate(row):
                if ch == "#":
                    m.putpixel((x + i, y), 255)
        x += len(g[0]) + 1
    return m


def logo(lines: list, scale: int) -> Image.Image:
    """Gold title with a 1-font-pixel dark outline and a drop shadow, `scale` px per font pixel."""
    masks = [text_mask(t) for t in lines]
    w = max(m.width for m in masks) + 4
    h = len(masks) * 9 + 3
    base = Image.new("L", (w, h), 0)
    for i, m in enumerate(masks):
        base.paste(m, ((w - m.width) // 2, 2 + i * 9))
    img = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    out = Image.new("L", (w, h), 0)  # outline: ink dilated by 1
    for dx in (-1, 0, 1):
        for dy in (-1, 0, 1):
            out.paste(255, (0, 0), base.transform(base.size, Image.AFFINE, (1, 0, -dx, 0, 1, -dy)))
    shadow = out.transform(out.size, Image.AFFINE, (1, 0, 0, 0, 1, -1))
    img.paste((0, 0, 0, 140), (0, 0), shadow)
    img.paste(INK + (255,), (0, 0), out)
    grad = Image.new("RGBA", (w, h))
    for y in range(h):
        k = (y % 9) / 8
        grad.paste(tuple(int(a + (b - a) * k) for a, b in zip(GOLD_TOP, GOLD_BOT)) + (255,), (0, y, w, y + 1))
    img.paste(grad, (0, 0), base)
    return img.resize((w * scale, h * scale), Image.NEAREST)


def sky(w: int, h: int, top=(28, 22, 64), bot=(214, 104, 70)) -> Image.Image:
    """Dusk gradient in a few flat bands (pixel-art banding), with a sun."""
    img = Image.new("RGBA", (w, h))
    bands = 10
    for y in range(h):
        k = min(bands - 1, int(y / h * bands)) / (bands - 1)
        img.paste(tuple(int(a + (b - a) * k) for a, b in zip(top, bot)) + (255,), (0, y, w, y + 1))
    return img


def rider(pose: str = "mid") -> Image.Image:
    im = Image.open(SRC / f"rider_{pose}.png").convert("RGBA")
    return im.crop(im.getbbox())


def outlined(im: Image.Image, col=(255, 240, 200, 255)) -> Image.Image:
    """A 1 px light rim round the sprite so it reads on any background."""
    a = im.getchannel("A").point(lambda v: 255 if v > 0 else 0)
    w, h = im.size
    o = Image.new("RGBA", (w + 2, h + 2), (0, 0, 0, 0))
    rim = Image.new("L", (w + 2, h + 2), 0)
    for dx in (0, 1, 2):
        for dy in (0, 1, 2):
            rim.paste(255, (dx, dy), a)
    o.paste(col, (0, 0), rim)
    o.alpha_composite(im, (1, 1))
    return o


def icon_layers(size: int = 432) -> tuple:
    """Adaptive icon on a 108 px grid (Android's 108 dp; the launcher shows about the central
    72 and masks it to a circle or squircle): background (dusk sky, sun, hills) and foreground
    (the rider, inside the central 66 safe circle)."""
    g = 108
    bg = sky(g, g)
    d = ImageDraw.Draw(bg)
    d.ellipse((60, 40, 88, 68), fill=(255, 214, 120, 255))
    d.ellipse((64, 44, 84, 64), fill=(255, 236, 170, 255))
    d.rectangle((0, 80, g, g), fill=(40, 24, 48, 255))
    d.line((0, 79, g, 79), fill=(90, 50, 80, 255))
    fg = Image.new("RGBA", (g, g), (0, 0, 0, 0))
    r = outlined(rider("mid"))
    fg.alpha_composite(r, ((g - r.width) // 2, (g - r.height) // 2 + 2))
    return bg.resize((size, size), Image.NEAREST), fg.resize((size, size), Image.NEAREST)


def main() -> None:
    OUT.mkdir(parents=True, exist_ok=True)
    bg, fg = icon_layers(432)
    bg.save(OUT / "icon_bg_432.png")
    fg.save(OUT / "icon_fg_432.png")
    # Legacy and desktop icons: both layers, cropped to the part a launcher shows (central 72 of 108).
    full = bg.copy()
    full.alpha_composite(fg)
    crop = full.crop((72, 72, 360, 360))  # 432 * (18/108) .. 432 * (90/108)
    crop.resize((512, 512), Image.LANCZOS).save(OUT / "icon.png")
    crop.resize((192, 192), Image.LANCZOS).save(OUT / "icon_192.png")
    # Splash: 640x360 pixel art at 2x.
    sp = sky(640, 360, top=(14, 14, 34), bot=(120, 60, 74))
    d = ImageDraw.Draw(sp)
    d.ellipse((480, 170, 600, 290), fill=(240, 170, 100, 255))
    d.rectangle((0, 300, 640, 360), fill=(26, 18, 34, 255))
    lg = logo(["FLYING WITH", "SHARP OBJECTS"], 5)
    sp.alpha_composite(lg, ((640 - lg.width) // 2, 24))
    r = outlined(rider("mid"))
    r3 = r.resize((r.width * 4, r.height * 4), Image.NEAREST)
    sp.alpha_composite(r3, ((640 - r3.width) // 2, 316 - r3.height))
    sp.resize((1280, 720), Image.NEAREST).save(OUT / "splash.png")
    logo(["FLYING WITH", "SHARP OBJECTS"], 1).save(OUT / "logo.png")
    # Discord: server icon (512, shown as a circle: same framing as the launcher icon) and
    # server banner / invite splash (960x540, the boot splash scaled down).
    crop.resize((512, 512), Image.LANCZOS).save(OUT / "discord_icon.png")
    sp.resize((960, 540), Image.NEAREST).save(OUT / "discord_banner.png")
    print("wrote", sorted(p.name for p in OUT.glob("*.png")))


if __name__ == "__main__":
    main()
