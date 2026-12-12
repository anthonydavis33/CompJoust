"""Complete a rider's hips and thighs (the part the mount hid when the rider was cut out of the
mount image), so riders look whole on any mount. The edit model redraws the rider alone; only
its pixels below the torso where the rider layer is empty are added. One-off repair used for
the starter and premium riders; see DESIGN.md "One shared rider body"."""
import sys
from PIL import Image
import gen_cosmetics as g

PROMPT = ("complete this rider so the whole body is drawn: add the missing hips and thighs in {pants}, "
          "seated with knees bent as if riding, joining the torso to the lower legs. Keep the head, torso, "
          "arms, hands and boots exactly the same and in place. No horse, no saddle, no lance.")
TOP = 38  # art px: fill only below the torso (the arms and hand stay as they are)


def fill(rid: str, edited: Image.Image) -> int:
    d = g.OUT / "rider" / rid
    orig, hand = g.load(d / "rider.png"), g.load(d / "hand.png")
    op, hp, ep = orig.load(), hand.load(), edited.load()
    n = 0
    for y in range(TOP, 128):
        for x in range(128):
            if op[x, y][3] <= 8 and hp[x, y][3] <= 8 and ep[x, y][3] > 8:
                op[x, y] = ep[x, y]
                n += 1
    orig.save(d / "rider.png")
    return n


def edit_full(rid: str, pants: str, seed: int) -> Image.Image:
    d = g.OUT / "rider" / rid
    full = g.load(d / "rider.png")
    full.alpha_composite(g.load(d / "hand.png"))
    out = g.edit(full, PROMPT.format(pants=pants), seed)
    dx, dy = g.best_offset(out, full, radius=4)
    out = g.shift(out, dx, dy)
    out.save(g.WORK / f"fullbody_{rid}_{seed}.png")
    return out


if __name__ == "__main__":
    rid, pants, seed = sys.argv[1], sys.argv[2], int(sys.argv[3])
    print(rid, "filled", fill(rid, edit_full(rid, pants, seed)), "px")
