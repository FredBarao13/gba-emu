#!/usr/bin/env python3
"""Gera o ícone do app (1024x1024, sem transparência): um portátil genérico sobre um degradê."""
import sys
from PIL import Image, ImageDraw, ImageFilter

S = 1024
out = sys.argv[1] if len(sys.argv) > 1 else "App/Assets.xcassets/AppIcon.appiconset/AppIcon.png"

# Fundo em degradê diagonal (índigo -> roxo)
bg = Image.new("RGB", (S, S))
px = bg.load()
c1, c2 = (52, 36, 140), (143, 62, 190)
for y in range(S):
    for x in range(S):
        t = (x + y) / (2 * S - 2)
        px[x, y] = tuple(int(c1[i] + (c2[i] - c1[i]) * t) for i in range(3))

# Sombra do aparelho
shadow = Image.new("RGBA", (S, S), (0, 0, 0, 0))
ImageDraw.Draw(shadow).rounded_rectangle((120, 300, 904, 760), radius=130, fill=(0, 0, 0, 120))
shadow = shadow.filter(ImageFilter.GaussianBlur(26))
bg = Image.alpha_composite(bg.convert("RGBA"), shadow.transform(shadow.size, Image.AFFINE, (1, 0, 0, 0, 1, -22)))

d = ImageDraw.Draw(bg)
# Corpo do portátil
d.rounded_rectangle((110, 290, 914, 740), radius=130, fill=(236, 236, 244, 255))
d.rounded_rectangle((110, 290, 914, 740), radius=130, outline=(255, 255, 255, 255), width=6)
# Moldura e tela
d.rounded_rectangle((290, 345, 700, 580), radius=34, fill=(40, 40, 58, 255))
d.rounded_rectangle((318, 372, 672, 552), radius=14, fill=(138, 214, 142, 255))
# "Pixels" na tela
for (x, y, w, h, col) in [(360, 500, 90, 34, (46, 120, 70)), (470, 460, 60, 34, (46, 120, 70)),
                          (540, 420, 100, 34, (46, 120, 70)), (590, 500, 50, 34, (220, 90, 80))]:
    d.rectangle((x, y, x + w, y + h), fill=col)
# D-pad
cx, cy, a, r = 200, 470, 30, 70
d.rounded_rectangle((cx - r, cy - a, cx + r, cy + a), radius=14, fill=(70, 70, 92, 255))
d.rounded_rectangle((cx - a, cy - r, cx + a, cy + r), radius=14, fill=(70, 70, 92, 255))
# Botões A e B
d.ellipse((800, 395, 880, 475), fill=(200, 60, 90, 255))
d.ellipse((728, 470, 808, 550), fill=(200, 60, 90, 255))
# Start / Select
d.rounded_rectangle((420, 640, 490, 666), radius=13, fill=(150, 150, 170, 255))
d.rounded_rectangle((530, 640, 600, 666), radius=13, fill=(150, 150, 170, 255))
# Ombros (L/R)
d.rounded_rectangle((150, 240, 330, 300), radius=30, fill=(214, 214, 226, 255))
d.rounded_rectangle((694, 240, 874, 300), radius=30, fill=(214, 214, 226, 255))

bg.convert("RGB").save(out, "PNG")
print("ícone gravado em", out)
