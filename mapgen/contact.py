import sys, os
from PIL import Image, ImageDraw

src = sys.argv[1]
out = sys.argv[2]
names = sys.argv[3:]
T = 320
cols = 4
rows = (len(names) + cols - 1) // cols
sheet = Image.new("RGB", (cols * T, rows * (T + 18)), (40, 40, 40))
d = ImageDraw.Draw(sheet)
for i, n in enumerate(names):
    im = Image.open(os.path.join(src, n)).convert("RGBA")
    bg = Image.new("RGBA", im.size, (255, 0, 255, 255))
    im = Image.alpha_composite(bg, im).convert("RGB")
    im.thumbnail((T, T))
    x, y = (i % cols) * T, (i // cols) * (T + 18)
    sheet.paste(im, (x, y + 18))
    d.text((x + 2, y + 2), f"{n} {Image.open(os.path.join(src, n)).size}", fill=(255, 255, 0))
sheet.save(out)
