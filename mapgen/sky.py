"""Convert the top-half hemispherical panorama in tok_skybox.png into 6 Roblox skybox faces."""
import math, os
from PIL import Image

SRC = r"C:\Users\Julian\Downloads\toyiko models\textures\tok_skybox.png"
OUT = os.path.join(os.path.dirname(__file__), "tex")
N = 1024

src = Image.open(SRC).convert("RGB")
W = src.width
H = 1000  # top panorama: row 0 = zenith, row H = horizon
px = src.load()


def sample(dx, dy, dz):
    lon = math.atan2(dx, -dz)  # 0 = looking -Z
    u = (lon / (2 * math.pi) + 0.5) % 1.0
    lat = math.asin(max(-1, min(1, dy)))
    x = min(W - 1, int(u * W))
    if lat >= 0:
        y = min(H - 1, int((1 - lat / (math.pi / 2)) * H))
        return px[x, y]
    # below horizon: fade horizon colour to dark navy
    r, g, b = px[x, H - 2]
    t = min(1.0, -lat / 0.35)
    base = (8, 12, 20)
    return tuple(int(c * (1 - t) + bc * t) for c, bc in zip((r, g, b), base))


# (forward, right, up) basis per face, viewer inside the cube
FACES = {
    "Ft": ((0, 0, -1), (1, 0, 0), (0, 1, 0)),
    "Bk": ((0, 0, 1), (-1, 0, 0), (0, 1, 0)),
    "Lf": ((-1, 0, 0), (0, 0, -1), (0, 1, 0)),
    "Rt": ((1, 0, 0), (0, 0, 1), (0, 1, 0)),
    "Up": ((0, 1, 0), (1, 0, 0), (0, 0, 1)),
    "Dn": ((0, -1, 0), (1, 0, 0), (0, 0, -1)),
}

for name, (f, r, u) in FACES.items():
    im = Image.new("RGB", (N, N))
    o = im.load()
    for j in range(N):
        b = 1 - 2 * (j + 0.5) / N
        for i in range(N):
            a = 2 * (i + 0.5) / N - 1
            d = [f[k] + a * r[k] + b * u[k] for k in range(3)]
            l = math.sqrt(d[0] ** 2 + d[1] ** 2 + d[2] ** 2)
            o[i, j] = sample(d[0] / l, d[1] / l, d[2] / l)
    im.save(os.path.join(OUT, f"sky_{name}.png"))
    print("wrote", name)
