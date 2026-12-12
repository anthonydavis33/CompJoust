"""Match-intro character art: each base rider standing on foot (off its mount), an intro
animation, and every helmet and chest cosmetic as an equipment layer on that animation, so the
intro wears the player's own armour. Uses PixelLab characters and equipment
(https://api.pixellab.ai/v2/llms.txt).

Steps (state in build/intro/state.json; images in build/intro/<rider>/):
  python tools/art/make_intro.py char <rider> [seed]        standing character, side view
  python tools/art/make_intro.py anim <rider> [seed]        the rider's intro animation (east)
  python tools/art/make_intro.py item <rider> <slot/id>      an equipment item (helmet/x, chest/x)
  python tools/art/make_intro.py dress <rider>               put the worn items on the intro
  python tools/art/make_intro.py export <rider>              download layers, write game art
  python tools/art/make_intro.py show <rider>                print the character's state

Token: PIXELLAB_API_TOKEN (never printed).
"""
from __future__ import annotations

import io
import json
import sys
import zipfile
from pathlib import Path

from PIL import Image

sys.path.insert(0, str(Path(__file__).parent))
import pl_client as pl  # noqa: E402

ROOT = Path(__file__).resolve().parents[2]
WORK = ROOT / "build" / "intro"
STATE = WORK / "state.json"
SIZE = 96  ## frame size: the intro shows the rider at about 2x on a 640x360 screen

## The base riders on foot, matching their in-game look (tools/art/recipes.json "rider").
RIDERS = {
    "knight": {
        "desc": "a young knight standing in side view facing right, short brown hair, white cloth tunic, "
                "brown leather belt, brown trousers and tall brown boots, no armor, no helmet, a sword at "
                "the hip, proud upright stance, pixel art game character",
        "effect": "holy",
        "intro": "kneels down on one knee with head bowed in prayer, holds still, then rises slowly and "
                 "stands tall with chest out and chin raised",
    },
    "squire": {
        "desc": "a young squire standing in side view facing right, blond hair in a braid, red cloth tunic, "
                "brown belt, dark trousers and dark boots, no armor, no helmet, pixel art game character",
        "effect": "storm",
        "intro": "raises one open hand straight up high above the head, braces as if struck by a jolt, "
                 "body shaking, then clenches the fist and brings it down to the chest, standing ready",
    },
    "void": {
        "desc": "a cosmic void being standing in side view facing right, the whole body and clothes are pure "
                "flat black like empty space with tiny stars, a smooth white featureless mask covers the face, "
                "pixel art game character",
        "effect": "void",
        "intro": "holds one open hand out in front at chest height palm up, gazes at it, slowly turns the "
                 "hand as if something floats above it, then closes the hand into a fist and lowers it",
    },
}

## Equipment items made from the in-game helmet and chest cosmetics (same looks).
ITEMS = {
    "helmet/great_helm": ("head", "a closed steel knight great helm with a narrow eye slit"),
    "helmet/plumed": ("head", "an open-faced bronze helmet with a tall red feather plume"),
    "helmet/neon_visor": ("head", "a sleek black cyberpunk helmet with a glowing cyan visor slit and magenta neon lines"),
    "helmet/skull": ("head", "a helmet made from a large horned animal skull, ivory bone with dark eye holes"),
    "helmet/smoke_hood": ("head", "a hood of swirling dark grey smoke hiding the face, two small glowing white eyes"),
    "chest/steel_plate": ("top", "a shiny steel plate cuirass covering the torso, with round steel shoulder pauldrons"),
    "chest/gold_scale": ("top", "golden scale mail chest armor with a blue sash"),
    "chest/neon": ("top", "a sleek black cyberpunk armor suit on the torso and arms with glowing cyan and magenta neon strips"),
    "chest/bone": ("top", "armor of ivory bones: a ribcage breastplate and bone shoulder guards"),
    "chest/smoke": ("top", "dark grey armor made of swirling black smoke on the torso and arms, wisps curling off it"),
}


def load_state() -> dict:
    return json.loads(STATE.read_text()) if STATE.exists() else {}


def save_state(st: dict) -> None:
    WORK.mkdir(parents=True, exist_ok=True)
    STATE.write_text(json.dumps(st, indent=2))


def rider_ref(rider: str) -> Image.Image:
    """The in-game rider layer, cropped: the style reference."""
    img = Image.open(ROOT / "art" / "cosmetics" / "rider" / rider / "rider.png").convert("RGBA")
    img = img.crop(img.getbbox())
    k = min(160 // img.width, 160 // img.height)
    return img.resize((img.width * k, img.height * k), Image.NEAREST)


def job_of(resp: dict) -> str | None:
    return resp.get("background_job_id") or resp.get("job_id") or (resp.get("data") or {}).get("background_job_id")


def cmd_char(rider: str, seed: int = 701) -> None:
    body = {
        "description": RIDERS[rider]["desc"],
        "image_size": {"width": SIZE, "height": SIZE},
        "method": "create_with_style",
        "view": "side",
        "template_id": "mannequin",
        "reference_image": pl.img_to_b64(rider_ref(rider)),
        "seed": seed,
        "no_background": True,
    }
    r = pl.post("/create-character-pro", body)
    print("create:", {k: v for k, v in r.items() if k not in ("images",)})
    job = job_of(r)
    if job:
        pl.wait_job(job, limit=1200)
    cid = r.get("character_id") or (r.get("data") or {}).get("character_id")
    st = load_state()
    st.setdefault(rider, {})["character_id"] = cid
    save_state(st)
    cmd_show(rider)


def cmd_show(rider: str) -> None:
    cid = load_state()[rider]["character_id"]
    c = pl.get(f"/characters/{cid}")
    slim = json.loads(json.dumps(c))
    print(json.dumps(slim, indent=1)[:3000])


def cmd_anim(rider: str, seed: int = 711, frames: int = 16) -> None:
    cid = load_state()[rider]["character_id"]
    body = {
        "character_id": cid,
        "mode": "v3",
        "action_description": RIDERS[rider]["intro"],
        "animation_name": "intro",
        "directions": ["east"],
        "frame_count": frames,
        "seed": seed,
    }
    r = pl.post("/characters/animations", body)
    print("anim:", json.dumps(r)[:600])
    for j in r.get("background_job_ids") or ([job_of(r)] if job_of(r) else []):
        pl.wait_job(j, limit=1800)
    st = load_state()
    st[rider].setdefault("anims", []).append({"group": r.get("animation_group_id"), "seed": seed})
    save_state(st)


def frames_of(rider: str, group: str | None = None, direction: str = "east") -> list:
    """The animation's frames (Image list) for `group` (default: the latest intro)."""
    cid = load_state()[rider]["character_id"]
    c = pl.get(f"/characters/{cid}")
    anims = c.get("animations") or []
    out = []
    for a in anims:
        if group and a.get("animation_group_id") != group:
            continue
        for d in a.get("directions") or []:
            if d.get("direction") == direction:
                out = [Image.open(io.BytesIO(pl.download(u))).convert("RGBA") for u in d.get("frames") or []]
    return out


def cmd_item(rider: str, key: str) -> None:
    cid = load_state()[rider]["character_id"]
    slot, desc = ITEMS[key]
    r = pl.post(f"/characters/{cid}/equipment/items", {"slot": slot, "description": desc, "name": key})
    print("item:", json.dumps(r)[:400])
    job = job_of(r)
    if job:
        pl.wait_job(job, limit=1800)
    st = load_state()
    st[rider].setdefault("items", {})[key] = r.get("item_id") or (r.get("item") or {}).get("id")
    save_state(st)


def cmd_dress(rider: str, estimate: bool = False) -> None:
    st = load_state()[rider]
    cid = st["character_id"]
    group = st["anims"][-1]["group"]
    ids = [v for v in st.get("items", {}).values() if v]
    r = pl.post(f"/characters/{cid}/equipment/animations/{group}", {"item_ids": ids, "estimate": estimate})
    print("dress:", json.dumps(r)[:400])
    job = job_of(r)
    if job and not estimate:
        pl.wait_job(job, limit=2400)


def cmd_export(rider: str) -> None:
    """Download the dressed animation's layers and write the game art: one horizontal strip per
    layer (bare body, then each item) in art/cosmetics/rider/<rider>/intro/, all cropped to one
    shared box so they stay aligned, and the "intro" entry in the rider's item.json."""
    st = load_state()[rider]
    cid = st["character_id"]
    try:
        data = pl.download(f"{pl.BASE}/characters/{cid}/equipment/export")
    except Exception as e:  # no equipment yet: 404; use the plain animation, bare only
        print("no equipment export (%s): bare animation only" % e)
        data = None
    if data:
        (WORK / f"{rider}_export.zip").write_bytes(data)
        z = zipfile.ZipFile(io.BytesIO(data))
        outfit = json.loads(z.read("outfit.json"))
        names = z.namelist()

        def anim_frames(prefix: str) -> list:
            fs = sorted(n for n in names if n.startswith(prefix) and "/animations/intro" in n and "/east/" in n)
            return [Image.open(io.BytesIO(z.read(n))).convert("RGBA") for n in fs]

        layers = {"bare": anim_frames("bare/")}
    else:
        outfit = {"items": []}
        layers = {"bare": frames_of(rider, st["anims"][-1]["group"])}
    n = len(layers["bare"])
    for it in outfit["items"]:
        fr = anim_frames(it["folder"] + "/")
        if len(fr) == n:
            layers[it["name"]] = fr  # "helmet/great_helm", "chest/steel_plate"
        else:
            print("skip (not on the intro yet):", it["name"], len(fr))
    box = None
    for fr in layers.values():
        for f in fr:
            bb = f.getbbox()
            if bb:
                box = bb if box is None else (min(box[0], bb[0]), min(box[1], bb[1]), max(box[2], bb[2]), max(box[3], bb[3]))
    w, h = box[2] - box[0], box[3] - box[1]
    out = ROOT / "art" / "cosmetics" / "rider" / rider / "intro"
    out.mkdir(parents=True, exist_ok=True)
    for old in out.glob("*.png"):
        old.unlink()
    for key, fr in layers.items():
        strip = Image.new("RGBA", (w * n, h))
        for i, f in enumerate(fr):
            strip.alpha_composite(f.crop(box), (i * w, 0))
        strip.save(out / (key.replace("/", "_") + ".png"))
    # Feet: the bottom-centre of the body in the first frame (standing), in the cropped frame.
    b0 = layers["bare"][0].getbbox()
    foot = [round((b0[0] + b0[2]) / 2 - box[0], 1), b0[3] - box[1]]
    order = {"top": 0, "head": 1}
    items = sorted((k for k in layers if k != "bare"), key=lambda k: order.get(ITEMS[k][0], 5))
    meta_p = ROOT / "art" / "cosmetics" / "rider" / rider / "item.json"
    meta = json.loads(meta_p.read_text())
    meta["intro"] = {"frames": n, "size": [w, h], "foot": foot, "effect": RIDERS[rider]["effect"], "items": items}
    hands = [hand_of(f.crop(box), RIDERS[rider]["effect"]) for f in layers["bare"]]
    if any(hands):
        meta["intro"]["hand"] = hands
    meta_p.write_text(json.dumps(meta, indent=2) + "\n")
    import gen_cosmetics  # noqa: E402
    gen_cosmetics.write_catalog()
    print("intro", rider, meta["intro"])


def hand_of(f: Image.Image, effect: str) -> list | None:
    """Where the effect's hand is in a (cropped) frame, for IntroStage to aim at: storm, the
    highest pixel in front of the face (the raised fist); void, the frontmost (rightmost) pixel between the
    shoulders and the waist (the hand held out)."""
    a = f.getchannel("A")
    px = a.load()
    W, H = f.size
    bb = f.getbbox()
    if not bb:
        return None
    if effect == "storm":  # in front of the face (past the body's middle + 12), the highest pixel
        x0 = (bb[0] + bb[2]) // 2 + 12
        for y in range(bb[1], bb[3]):
            xs = [x for x in range(x0, W) if px[x, y] > 128]
            if xs:
                return [round(sum(xs) / len(xs), 1), y]
        return None
    if effect == "void":
        top, bot = bb[1] + (bb[3] - bb[1]) * 0.2, bb[1] + (bb[3] - bb[1]) * 0.6
        best = None
        for y in range(int(top), int(bot)):
            for x in range(W - 1, -1, -1):
                if px[x, y] > 128:
                    if best is None or x > best[0]:
                        best = [x, y]
                    break
        return best
    return None


def sheet(frames: list, path: Path, scale: int = 3) -> None:
    w = frames[0].width
    o = Image.new("RGBA", (w * len(frames), frames[0].height), (40, 40, 55, 255))
    for i, f in enumerate(frames):
        o.alpha_composite(f, (i * w, 0))
    o.resize((o.width * scale, o.height * scale), Image.NEAREST).save(path)


def main() -> None:
    cmd, rider, *rest = sys.argv[1:]
    if cmd == "char":
        cmd_char(rider, int(rest[0]) if rest else 701)
    elif cmd == "anim":
        cmd_anim(rider, int(rest[0]) if rest else 711)
    elif cmd == "item":
        cmd_item(rider, rest[0])
    elif cmd == "dress":
        cmd_dress(rider, "--estimate" in rest)
    elif cmd == "export":
        cmd_export(rider)
    elif cmd == "show":
        cmd_show(rider)
    else:
        raise SystemExit(__doc__)


if __name__ == "__main__":
    main()
