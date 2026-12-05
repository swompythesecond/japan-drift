"""Procedural tiling PBR facade textures for japan drift (MaterialVariant sets).

Each style -> <style>_color.png (sRGB), _normal.png (OpenGL, +Y up), _rough.png, _metal.png, _emit.png
The tile is square: TILE studs x TILE studs over N px, so StudsPerTile = TILE. Seamless (everything wraps).

usage: python tools/facades.py [style ...]      (writes into tools/tex/; needs numpy + Pillow)
Then upload the PNGs (Studio Asset Manager, or the Studio MCP upload_image tool) and put the new asset ids
into scripts/ServerStorage/MapGen/Facades.luau (F.STYLES), and run Facades.ensure() in Studio.
The seeds are fixed, so re-running gives the same images.
"""
import os, sys
import numpy as np
from PIL import Image

N = 1024
OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "tex")
os.makedirs(OUT, exist_ok=True)


def save(arr, name, mode="L"):
    a = np.clip(arr, 0, 1)
    if mode == "L":
        Image.fromarray((a * 255 + 0.5).astype(np.uint8), "L").save(os.path.join(OUT, name))
    else:
        Image.fromarray((a * 255 + 0.5).astype(np.uint8), "RGB").save(os.path.join(OUT, name))


def blur_wrap(a, r):
    # cheap separable box blur with wrap-around (seamless)
    if r <= 0:
        return a
    out = a.copy()
    for axis in (0, 1):
        acc = np.zeros_like(out)
        for k in range(-r, r + 1):
            acc += np.roll(out, k, axis=axis)
        out = acc / (2 * r + 1)
    return out


def normal_from_height(h, strength):
    dx = (np.roll(h, -1, axis=1) - np.roll(h, 1, axis=1)) * 0.5
    dy = (np.roll(h, -1, axis=0) - np.roll(h, 1, axis=0)) * 0.5
    nx, ny, nz = -dx * strength, dy * strength, np.ones_like(h)  # image rows go down: +Y (OpenGL) = up
    l = np.sqrt(nx * nx + ny * ny + nz * nz)
    return np.stack([nx / l * 0.5 + 0.5, ny / l * 0.5 + 0.5, nz / l * 0.5 + 0.5], axis=-1)


def srgb(c):
    return np.array(c, dtype=np.float64) / 255.0


def band_mask(coord, period, start, width):
    """1 where (coord - start) mod period < width (coord in studs, wraps)."""
    return (np.mod(coord - start, period) < width).astype(np.float64)


class Facade:
    def __init__(self, tile, seed):
        self.tile = tile
        self.ppx = N / tile
        self.rng = np.random.default_rng(seed)
        ys, xs = np.mgrid[0:N, 0:N].astype(np.float64)
        # studs: x to the right, y UP from the bottom edge (row N-1 = 0 studs)
        self.x = (xs + 0.5) / self.ppx
        self.y = (N - 0.5 - ys) / self.ppx
        self.color = np.zeros((N, N, 3))
        self.rough = np.ones((N, N)) * 0.5
        self.metal = np.zeros((N, N))
        self.emit = np.zeros((N, N))
        self.height = np.zeros((N, N))

    def fill(self, mask, color=None, rough=None, metal=None, height=None, emit=None):
        m = mask > 0.5
        if color is not None:
            c = np.asarray(color, dtype=np.float64)
            if c.ndim == 1:
                self.color[m] = c
            else:
                self.color[m] = c[m]
        if rough is not None:
            self.rough[m] = rough if np.isscalar(rough) else rough[m]
        if metal is not None:
            self.metal[m] = metal if np.isscalar(metal) else metal[m]
        if height is not None:
            self.height[m] = height if np.isscalar(height) else height[m]
        if emit is not None:
            self.emit[m] = emit if np.isscalar(emit) else emit[m]

    def noise(self, scale_px, amp):
        n = self.rng.standard_normal((N, N))
        n = blur_wrap(n, scale_px)
        n = n / (n.std() + 1e-9)
        return n * amp

    def panes(self, x0s, width, y0s, height):
        """list of (mask, cx, cy) for window panes: x0s/y0s in studs (left/bottom), all wrap."""
        out = []
        for row, y0 in enumerate(y0s):
            for col, x0 in enumerate(x0s):
                m = band_mask(self.x, self.tile, x0, width) * band_mask(self.y, self.tile, y0, height)
                out.append((row, col, m))
        return out

    def windows(self, pane_masks, lit_p, glass, lit_cols, glass_rough=0.05, glass_metal=0.85, blinds_p=0.4):
        rng = self.rng
        # which panes are lit: per floor a busyness, then runs of 1-5 neighbouring panes lit together
        lit = {}
        rows = sorted(set(r for r, c, m in pane_masks))
        cols = sorted(set(c for r, c, m in pane_masks))
        for r in rows:
            floor_p = min(0.95, lit_p * rng.choice([0.15, 0.5, 1.0, 1.0, 1.6, 2.2]))
            c = 0
            while c < len(cols):
                run = int(rng.integers(1, 6))
                on = rng.random() < floor_p
                col = lit_cols[rng.integers(len(lit_cols))]
                for k in range(run):
                    if c + k < len(cols):
                        lit[(r, cols[c + k])] = col if on else None
                c += run
        for r, cidx, m in pane_masks:
            ys = self.y[m > 0.5]
            xs = self.x[m > 0.5]
            if len(ys) == 0:
                continue
            ylo, yhi = ys.min(), ys.max()
            xlo, xhi = xs.min(), xs.max()
            # local pane coords 0..1 (handles wrapped panes well enough: they're never split here)
            v = (self.y - ylo) / max(yhi - ylo, 1e-6)
            u = (self.x - xlo) / max(xhi - xlo, 1e-6)
            if lit.get((r, cidx)) is not None:
                col = srgb(lit[(r, cidx)])
                level = rng.uniform(0.55, 1.0)
                # interior: brighter near the ceiling, a darker floor zone, maybe blinds, maybe a dark block
                inner = 0.75 + 0.25 * np.clip(v, 0, 1)
                if rng.random() < blinds_p:
                    slats = 0.75 + 0.25 * (np.mod(self.y * 6.0, 1.0) < 0.55)
                    drop = rng.uniform(0.35, 1.0)  # blinds down to here (from the top)
                    inner = np.where(v > 1 - drop, inner * slats, inner)
                if rng.random() < 0.35:
                    bx = rng.uniform(0.05, 0.6)
                    bw = rng.uniform(0.15, 0.35)
                    bh = rng.uniform(0.25, 0.5)
                    blk = (u > bx) & (u < bx + bw) & (v < bh)
                    inner = np.where(blk, inner * 0.35, inner)
                e = np.clip(level * inner, 0, 1)
                c = col[None, None, :] * (0.55 + 0.45 * e)[..., None]
                self.fill(m, color=c, rough=0.55, metal=0.0, height=0.0, emit=e)
            else:
                g = srgb(glass)
                shade = 1.0 + 0.25 * (np.clip(v, 0, 1) - 0.5) + rng.uniform(-0.08, 0.08)
                c = g[None, None, :] * shade[..., None]
                self.fill(m, color=c, rough=glass_rough, metal=glass_metal, height=0.0, emit=0.0)

    def write(self, name, normal_strength=6.0, height_blur=1):
        save(self.color, name + "_color.png", "RGB")
        save(self.rough, name + "_rough.png")
        save(self.metal, name + "_metal.png")
        save(self.emit, name + "_emit.png")
        h = blur_wrap(self.height, height_blur)
        save(normal_from_height(h, normal_strength), name + "_normal.png", "RGB")
        # preview: day (color) and night (dark + emissive) side by side, half size
        day = self.color
        night = self.color * 0.12 + self.color * self.emit[..., None] * 1.6
        prev = np.concatenate([day, np.clip(night, 0, 1)], axis=1)
        Image.fromarray((np.clip(prev, 0, 1) * 255).astype(np.uint8), "RGB").resize((N, N // 2)).save(os.path.join(OUT, name + "_preview.png"))


WARM = [(255, 214, 158), (255, 226, 180), (255, 200, 140), (250, 236, 210), (215, 232, 255), (255, 244, 225)]


def curtain(name, glass, frame, spandrel, seed, lit_p=0.3, bay=6.0):
    TILE, FH = 96.0, 12.0
    f = Facade(TILE, seed)
    f.fill(np.ones((N, N)), color=srgb(frame), rough=0.35, metal=0.85, height=1.0)
    xs = [k * bay + 0.22 for k in range(int(TILE / bay))]
    ys = [k * FH + 0.85 for k in range(int(TILE / FH))]
    panes = f.panes(xs, bay - 0.44, ys, FH - 0.85 * 2)
    f.windows(panes, lit_p, glass, WARM)
    # spandrel band at every floor line (metal panel), slightly recessed
    sp = band_mask(f.y, FH, -0.85, 1.7)
    f.fill(sp, color=srgb(spandrel) * (1 + f.noise(2, 0.03))[..., None], rough=0.4, metal=0.8, height=0.55)
    # mullions again on top (continuous verticals)
    mul = band_mask(f.x, bay, -0.22, 0.44)
    f.fill(mul, color=srgb(frame), rough=0.35, metal=0.85, height=1.0)
    f.write(name)


def ribbon(name, wall, glass, seed, lit_p=0.35):
    TILE, FH = 96.0, 12.0
    f = Facade(TILE, seed)
    wallc = srgb(wall)[None, None, :] * (1 + f.noise(3, 0.035))[..., None]
    f.fill(np.ones((N, N)), color=wallc, rough=0.85, metal=0.0, height=1.0)
    # horizontal tile joints on the wall bands
    joints = band_mask(f.y, 0.9, 0, 0.07)
    f.fill(joints, color=srgb(wall) * 0.82, height=0.85)
    bay = 4.0
    xs = [k * bay + 0.15 for k in range(int(TILE / bay))]
    ys = [k * FH + 3.2 for k in range(int(TILE / FH))]
    panes = f.panes(xs, bay - 0.3, ys, 6.4)
    f.windows(panes, lit_p, glass, WARM, glass_metal=0.6)
    # window frame (thin dark aluminium) around the ribbon
    rib = band_mask(f.y, FH, 3.05, 6.7) * (1 - band_mask(f.y, FH, 3.2, 6.4))
    f.fill(rib, color=srgb((60, 64, 70)), rough=0.4, metal=0.8, height=0.7)
    mul = band_mask(f.x, bay, -0.15, 0.3) * band_mask(f.y, FH, 3.05, 6.7)
    f.fill(mul, color=srgb((60, 64, 70)), rough=0.4, metal=0.8, height=0.7)
    f.write(name)


def punched(name, wall, glass, seed, lit_p=0.35, tile_size=0.6):
    TILE, FH = 96.0, 12.0
    f = Facade(TILE, seed)
    # small ceramic tiles
    base = srgb(wall)[None, None, :] * (1 + f.noise(1, 0.03))[..., None]
    f.fill(np.ones((N, N)), color=base, rough=0.45, metal=0.0, height=1.0)
    grout = np.maximum(band_mask(f.x, tile_size, 0, 0.06), band_mask(f.y, tile_size, 0, 0.06))
    f.fill(grout, color=srgb(wall) * 0.75, rough=0.9, height=0.9)
    bay = 6.0
    ww, wh, wy = 3.8, 5.8, 3.2
    xs = [k * bay + (bay - ww) / 2 for k in range(int(TILE / bay))]
    ys = [k * FH + wy for k in range(int(TILE / FH))]
    # frames
    for k in range(int(TILE / bay)):
        fr = band_mask(f.x, TILE, xs[k] - 0.3, ww + 0.6) * band_mask(f.y, FH, wy - 0.3, wh + 0.6)
        f.fill(fr, color=srgb((70, 72, 76)), rough=0.4, metal=0.7, height=0.6)
    panes = f.panes(xs, ww, ys, wh)
    f.windows(panes, lit_p, glass, WARM, glass_metal=0.55)
    # mid mullion + sill
    mm = band_mask(f.x, bay, bay / 2 - 0.12, 0.24) * band_mask(f.y, FH, wy, wh)
    f.fill(mm, color=srgb((70, 72, 76)), rough=0.4, metal=0.7, height=0.6)
    sill = band_mask(f.y, FH, wy - 0.55, 0.3) * band_mask(f.x, bay, (bay - ww) / 2 - 0.5, ww + 1.0)
    f.fill(sill, color=srgb(wall) * 1.08, rough=0.6, height=1.2)
    f.write(name)


def apartment(name, wall, seed, lit_p=0.45):
    TILE, FH = 88.0, 11.0
    f = Facade(TILE, seed)
    base = srgb(wall)[None, None, :] * (1 + f.noise(3, 0.025))[..., None]
    f.fill(np.ones((N, N)), color=base, rough=0.8, metal=0.0, height=1.0)
    bay = 5.5
    # sliding doors behind the balcony: from 0.8 up to 8.4 studs in each floor
    xs = [k * bay + 0.35 for k in range(int(TILE / bay))]
    ys = [k * FH + 0.8 for k in range(int(TILE / FH))]
    panes = f.panes(xs, bay - 0.7, ys, 7.6)
    f.windows(panes, lit_p, (44, 54, 68), WARM, glass_metal=0.5, blinds_p=0.6)
    # door frames
    df = band_mask(f.x, bay, -0.35, 0.7) * band_mask(f.y, FH, 0.8, 7.6)
    f.fill(df, color=srgb((95, 98, 102)), rough=0.4, metal=0.6, height=0.6)
    # balcony: slab edge + frosted railing panel in front of the lower part of the doors
    slab = band_mask(f.y, FH, 0.0, 0.8)
    f.fill(slab, color=srgb(wall) * 1.05, rough=0.7, height=1.4)
    rail = band_mask(f.y, FH, 0.8, 3.2)
    railc = srgb((150, 160, 170))[None, None, :] * (1 + 0.08 * (np.mod(f.y, FH) - 0.8) / 3.2)[..., None]
    f.fill(rail, color=railc, rough=0.25, metal=0.3, height=1.3, emit=0.0)
    rail_top = band_mask(f.y, FH, 3.85, 0.25)
    f.fill(rail_top, color=srgb((80, 84, 90)), rough=0.35, metal=0.8, height=1.6)
    # partition between every second balcony
    part = band_mask(f.x, bay * 2, -0.25, 0.5) * band_mask(f.y, FH, 0.8, FH - 0.8)
    f.fill(part, color=srgb(wall) * 0.95, rough=0.8, height=1.5)
    f.write(name, normal_strength=5.0)


STYLES = {
    "curtain_blue": lambda: curtain("curtain_blue", (58, 84, 120), (150, 158, 170), (52, 60, 72), 11),
    "curtain_teal": lambda: curtain("curtain_teal", (46, 86, 92), (70, 76, 84), (40, 46, 52), 12, lit_p=0.26, bay=5.0),
    "glass_light": lambda: curtain("glass_light", (66, 82, 104), (205, 208, 212), (190, 192, 196), 13, lit_p=0.36, bay=4.0),
    "ribbon": lambda: ribbon("ribbon", (176, 172, 164), (44, 56, 74), 14),
    "punched": lambda: punched("punched", (196, 186, 168), (42, 52, 68), 15),
    "apartment": lambda: apartment("apartment", (222, 218, 208), 16),
}

if __name__ == "__main__":
    names = sys.argv[1:] or list(STYLES)
    for n in names:
        STYLES[n]()
        print("wrote", n)
