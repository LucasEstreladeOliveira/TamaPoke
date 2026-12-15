#!/usr/bin/env python3
"""The DSi menu icon for TamaPoke Link: the watch app's pixel-art icon (the egg
in the meadow, tools/make_watch_icon.py), which is drawn on a 32 x 32 grid like
DS icons are, cut down to the 15 colours a DS icon has, as a 4-bit BMP.

  python3 ds/tools/make_icon.py      # writes ds/icon.bmp (needs Pillow)
"""
import os
import struct
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, '..', '..', 'tools'))
from make_watch_icon import draw  # noqa: E402
from PIL import Image  # noqa: E402

img = draw().convert('RGB').quantize(colors=15, method=Image.Quantize.MEDIANCUT, dither=Image.Dither.NONE)
pal = img.getpalette()[:45]
px = img.load()

# BMP, 4 bits a pixel: index 0 is the DS icon's transparent colour, so shift by one
colors = [(255, 0, 255)] + [tuple(pal[i:i + 3]) for i in range(0, 45, 3)]
rows = b''
for y in range(31, -1, -1):   # bottom-up
    line = bytearray()
    for x in range(0, 32, 2):
        line.append((px[x, y] + 1) << 4 | (px[x + 1, y] + 1))
    rows += bytes(line)
palette = b''.join(struct.pack('<BBBB', b, g, r, 0) for r, g, b in colors)
offset = 14 + 40 + len(palette)
header = struct.pack('<2sIHHI', b'BM', offset + len(rows), 0, 0, offset)
info = struct.pack('<IiiHHIIiiII', 40, 32, 32, 1, 4, 0, len(rows), 2835, 2835, 16, 16)
out = os.path.join(HERE, '..', 'icon.bmp')
with open(out, 'wb') as f:
    f.write(header + info + palette + rows)
print('wrote ds/icon.bmp')
