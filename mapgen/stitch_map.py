"""Stitch the top-down Studio captures into one map image, then cut it into 1024px tiles for upload."""
import glob, os, sys
from PIL import Image, ImageEnhance

SRC = sys.argv[1]  # folder with the capture jpgs
OUT = os.path.join(os.path.dirname(__file__), "minimap")
os.makedirs(OUT, exist_ok=True)

HALF = 6010            # world extent: x,z in [-HALF, HALF]
SIZE = 4096            # stitched image px
PPS = SIZE / (2 * HALF)
W, H = 1920, 971
K = H / 2800.0         # capture px per stud (footprint 2800 studs tall)


def find(tag):
    return glob.glob(os.path.join(SRC, f"*{tag}.jpg"))[0]


XS, ZS = [-4100, 0, 4100], [-5000, -2500, 0, 2500, 5000]
HIGH = [["0hsryr", "z3gxva", "by17w6"], ["scif99", "g4ma7s", "bh2zda"], ["fe9ysp", "uhtn9b", "m40gvg"],
        ["8d6l96", "9lktyf", "h5fsrs"], ["5o2my5", "43uj8z", "p7sio9"]]
# lower captures (terrain LOD shows the mountain road): only used inside the touge zone
LOW = {(0, 0): "d6taki", (1, 0): "d5qd44"}

canvas = Image.new("RGB", (SIZE, SIZE), (20, 70, 150))


def paste(tag, cx, cz, x0, x1, z0, z1):
    im = Image.open(find(tag)).convert("RGB")
    # world rect -> capture px
    box = (int(round(W / 2 + (x0 - cx) * K)), int(round(H / 2 + (z0 - cz) * K)),
           int(round(W / 2 + (x1 - cx) * K)), int(round(H / 2 + (z1 - cz) * K)))
    crop = im.crop(box)
    dw, dh = int(round((x1 - x0) * PPS)), int(round((z1 - z0) * PPS))
    crop = crop.resize((dw, dh), Image.LANCZOS)
    canvas.paste(crop, (int(round((x0 + HALF) * PPS)), int(round((z0 + HALF) * PPS))))


xb = [-HALF, -2050, 2050, HALF]
zb = [-HALF, -3750, -1250, 1250, 3750, HALF]
for r, cz in enumerate(ZS):
    for c, cx in enumerate(XS):
        paste(HIGH[r][c], cx, cz, xb[c], xb[c + 1], zb[r], zb[r + 1])

# touge zone (x < -3390, z < -2908) from the lower captures
TX, TZ = -3392, -2910
paste(LOW[(0, 0)], -4100, -5000, -HALF, TX, -HALF, -3750)
paste(LOW[(1, 0)], -4100, -2500, -HALF, TX, -3750, TZ)

canvas = ImageEnhance.Color(canvas).enhance(1.25)
canvas = ImageEnhance.Contrast(canvas).enhance(1.12)
canvas.save(os.path.join(OUT, "map_full.png"))
canvas.resize((1024, 1024), Image.LANCZOS).save(os.path.join(OUT, "map_preview.png"))

N = 4
t = SIZE // N
for r in range(N):
    for c in range(N):
        canvas.crop((c * t, r * t, (c + 1) * t, (r + 1) * t)).save(os.path.join(OUT, f"map_{r}_{c}.png"))
print("done", SIZE, "px,", N * N, "tiles")
