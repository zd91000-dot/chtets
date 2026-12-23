"""Рисует иконку: раскрытая книга, из которой поднимается звуковая волна. Нужен Pillow и numpy."""
import sys
import numpy as np
from PIL import Image, ImageDraw, ImageFilter

S = 3; N = 1024 * S
y, x = np.mgrid[0:N, 0:N].astype(np.float32) / N

def ramp(t, stops):
    t = np.clip(t, 0, 1)
    p = [s[0] for s in stops]
    return np.stack([np.interp(t, p, [s[1][c] for s in stops]) for c in range(3)], -1)

def img(a): return Image.fromarray(np.clip(a, 0, 255).astype(np.uint8), "RGB")
def mask(): m = Image.new("L", (N, N), 0); return m, ImageDraw.Draw(m)

bg = ramp(x * .35 + y * .75, [(0, (92, 62, 232)), (.55, (56, 30, 150)), (1, (24, 14, 72))])
glow = np.exp(-(((x - .5) / .36) ** 2 + ((y - .5) / .30) ** 2))[..., None]
im = img(bg + glow * np.array([95, 30, 70]))

# Волна: столбики со скруглением, симметрично от середины.
wave, d = mask()
h = [.20, .38, .30, .53, .30, .38, .20]
w, gap = .058, .098
for i, v in enumerate(h):
    cx = .5 + (i - 3) * gap
    base = .72
    d.rounded_rectangle([(cx - w / 2) * N, (base - v) * N, (cx + w / 2) * N, base * N], radius=w / 2 * N, fill=255)
im.paste(img(ramp((y - .18) / .48, [(0, (255, 214, 120)), (.5, (255, 138, 110)), (1, (255, 92, 150))])), (0, 0), wave)

# Книга: две страницы с мягким изгибом.
t = np.linspace(0, 1, 120)
def page(side, top, bottom, outer):
    px = .5 + side * outer * t
    curve = -.075 * np.sin(np.pi * t ** .75) + .012 * t
    up = [(a * N, (top + c) * N) for a, c in zip(px, curve)]
    dn = [(a * N, (bottom + c) * N) for a, c in zip(px, curve)]
    return up + dn[::-1]
shadow, d = mask()
for s in (-1, 1): d.polygon(page(s, .665, .845, .355), fill=150)
im.paste((16, 6, 56), (0, 0), shadow.filter(ImageFilter.GaussianBlur(16 * S)))
under, d = mask()
for s in (-1, 1): d.polygon(page(s, .69, .848, .372), fill=255)
im.paste((176, 160, 255), (0, 0), under)
pages, d = mask()
for s in (-1, 1): d.polygon(page(s, .66, .815, .352), fill=255)
u = np.abs(x - .5) / .352
im.paste(img(ramp(u, [(0, (196, 184, 240)), (.16, (244, 241, 255)), (.6, (255, 255, 255)), (1, (236, 231, 255))])), (0, 0), pages)

im.resize((1024, 1024), Image.LANCZOS).save(sys.argv[1], optimize=True)
