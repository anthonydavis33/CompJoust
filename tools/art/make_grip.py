"""Grave Grip hand: the side grip round a held rider and the closing animation (PixelLab).

The user's direction (2026-12-12): the hand grabs from the side like a skeleton hand round a
candle: palm against the rider, long bony fingers wrapping across the front, tips curling
round behind. A magenta post stands in for the rider while generating; it is keyed out, so
the rider shows between the fingers in game.

  python tools/art/make_grip.py pose [seed ...]     # end-pose candidates -> build/grip/pose_<seed>.png
  python tools/art/make_grip.py anim pose_<seed>_<k> [seed]   # in-betweens from the open hand to that pose
  python tools/art/make_grip.py save pose_<seed>_<k> <anim seed>   # grip_0..2.png into the item folder

Token: env PIXELLAB_API_TOKEN (never printed).
"""
import sys
from pathlib import Path

from PIL import Image

sys.path.insert(0, str(Path(__file__).parent))
import pl_client as pl  # noqa: E402

ROOT = Path(__file__).resolve().parents[2]
ITEM = ROOT / "art/cosmetics/death/bone_hand"
WORK = ROOT / "build/grip"
SIZE = 128
POST = (58, 106)  # magenta stand-in post (the rider), x range in the canvas
MAGENTA = (255, 0, 255, 255)

POSE_DESC = ("side view: a giant skeletal bone hand rising from the bottom left grips a thick plain magenta "
             "pillar from its left side, like a skeleton hand clutching a candle: the bony palm against the "
             "pillar's left edge, four long bony fingers wrapping across the front of the pillar with gaps between "
             "them, fingertips curling round its right edge, ivory bones, dark joints")
ANIM_ACTION = ("the skeletal hand swings onto the magenta post and closes, its long bony fingers curling round "
               "the front of the post to grip it from the side")


def canvas_with_post() -> Image.Image:
    c = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
    c.paste(Image.new("RGBA", (POST[1] - POST[0], SIZE), MAGENTA), (POST[0], 0))
    return c


def open_frame() -> Image.Image:
    """The open hand art reaching up beside the post, wrist at the bottom left."""
    c = canvas_with_post()
    hand = Image.open(ITEM / "hand_open.png").convert("RGBA")
    c.alpha_composite(hand, (4, SIZE - hand.height))
    return c


def _is_pillar(p) -> bool:
    r, g, b, a = p
    return a > 0 and r - g > 45 and b - g > 25


def _is_bone(p) -> bool:
    r, g, b, a = p
    return a > 0 and r > 140 and g > 120 and abs(r - g) < 40


def key_magenta(img: Image.Image) -> Image.Image:
    """The pillar (the rider stand-in) becomes transparent, and so does its dark outline:
    dark pixels touching the pillar or empty space but no bone."""
    img = img.convert("RGBA")
    w, h = img.size
    px = img.load()
    gone = [[_is_pillar(px[x, y]) or px[x, y][3] == 0 for x in range(w)] for y in range(h)]
    for _ in range(3):  # outlines can be a few pixels thick
        drop = []
        for y in range(h):
            for x in range(w):
                if gone[y][x] or sum(px[x, y][:3]) > 150:
                    continue
                near_gone = near_bone = False
                for dy in (-1, 0, 1):
                    for dx in (-1, 0, 1):
                        xx, yy = x + dx, y + dy
                        if 0 <= xx < w and 0 <= yy < h:
                            if gone[yy][xx] and _is_pillar(px[xx, yy]):
                                near_gone = True
                            if _is_bone(px[xx, yy]):
                                near_bone = True
                if near_gone and not near_bone:
                    drop.append((x, y))
        for x, y in drop:
            gone[y][x] = True
            px[x, y] = (255, 0, 255, 255)  # treat as pillar for the next pass
    for y in range(h):
        for x in range(w):
            if gone[y][x]:
                px[x, y] = (0, 0, 0, 0)
    return img


def style_ref() -> dict:
    """The open hand art on the working canvas: the style (and size) to match."""
    c = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
    hand = Image.open(ITEM / "hand_open.png").convert("RGBA")
    c.alpha_composite(hand, ((SIZE - hand.width) // 2, SIZE - hand.height))
    return {"image": pl.img_to_b64(c), "width": SIZE, "height": SIZE}


def pose(seeds: list[int]) -> None:
    WORK.mkdir(parents=True, exist_ok=True)
    (WORK / ".gdignore").touch()
    open_frame().save(WORK / "open_post.png")
    for sd in seeds:
        j = pl.post("/generate-with-style-v2", {
            "style_images": [style_ref()], "description": POSE_DESC, "seed": sd, "no_background": True,
            "style_description": "ivory skeleton bones, dark joints, single black outline, simple shading"})
        res = pl.wait_job(j["background_job_id"])
        imgs = res.get("images") or [res.get("image")]
        for k, im in enumerate(imgs):
            img = pl.b64_to_img(im)
            img.save(WORK / f"pose_{sd}_{k}_raw.png")
            key_magenta(img).save(WORK / f"pose_{sd}_{k}.png")
        print("pose", sd, len(imgs), "images", pl.usage_str(j))


def start_frame(end: Image.Image) -> Image.Image:
    """The open hand art reaching up beside the end pose's own pillar, wrist where the end
    pose's forearm is (bottom left)."""
    c = Image.new("RGBA", end.size, (0, 0, 0, 0))
    px = end.load()
    cp = c.load()
    for y in range(end.height):
        for x in range(end.width):
            if _is_pillar(px[x, y]):
                cp[x, y] = px[x, y]
    hand = Image.open(ITEM / "hand_open.png").convert("RGBA")
    c.alpha_composite(hand, (0, end.height - hand.height))
    return c


def anim(pose_name: str, seed: int = 401) -> None:
    end = Image.open(WORK / f"{pose_name}_raw.png").convert("RGBA")
    start = start_frame(end)
    start.save(WORK / f"start_{pose_name}.png")
    size = {"width": SIZE, "height": SIZE}
    body = {"start_image": {"image": pl.img_to_b64(start), "size": size},
            "end_image": {"image": pl.img_to_b64(end), "size": size},
            "action": ANIM_ACTION, "image_size": size, "seed": seed, "no_background": True}
    j = pl.post("/interpolation-v2", body)
    r = pl.wait_job(j["background_job_id"])
    frames = [pl.b64_to_img(d) for d in (r.get("images") or [])]
    for i, f in enumerate(frames):
        f.save(WORK / f"anim_{pose_name}_{seed}_{i}_raw.png")
        key_magenta(f).save(WORK / f"anim_{pose_name}_{seed}_{i}.png")
    print("anim", pose_name, seed, len(frames), "frames", pl.usage_str(j))


def save(pose_name: str, anim_seed: int) -> None:
    """grip_0..2.png: the two in-betweens, then the end pose (frame 0, the open hand, is the
    existing hand_open.png). Chosen 2026-12-12: pose_311_3 (seed 311, image 3), anim seed 401."""
    src = [WORK / f"anim_{pose_name}_{anim_seed}_0.png", WORK / f"anim_{pose_name}_{anim_seed}_1.png",
           WORK / f"{pose_name}.png"]
    for i, f in enumerate(src):
        Image.open(f).save(ITEM / f"grip_{i}.png")
    print("saved grip_0..2")


if __name__ == "__main__":
    cmd = sys.argv[1]
    args = [int(a) for a in sys.argv[2:] if a.lstrip('-').isdigit()]
    if cmd == "pose":
        pose(args or [301, 302, 303])
    elif cmd == "anim":
        anim(sys.argv[2], int(sys.argv[3]) if len(sys.argv) > 3 else 401)
    elif cmd == "save":
        save(sys.argv[2], int(sys.argv[3]))
