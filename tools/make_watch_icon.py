#!/usr/bin/env python3
"""Draw the Apple Watch app icon as pixel art (original artwork).

A spotted egg resting in the meadow under a dithered day sky: the same palette
and pixel style as the habitats from make_watch_scenes.py. Drawn on a 32 x 32
grid and scaled up 32x with hard edges to the 1024 x 1024 PNG Xcode wants.
watchOS crops the icon to a circle, so everything that matters sits inside it.

  python3 tools/make_watch_icon.py                  # writes the app icon
  python3 tools/make_watch_icon.py --preview p.png  # also a preview, masked round
"""
import math
import os
import sys

from PIL import Image, ImageDraw

N = 32
SCALE = 1024 // N
OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'watch', 'Resources',
                   'Assets.xcassets', 'AppIcon.appiconset', 'icon.png')

BAYER4 = [[0, 8, 2, 10], [12, 4, 14, 6], [3, 11, 1, 9], [15, 7, 13, 5]]
SKY = ['#5fb4ef', '#84c9f4', '#a9dcf7', '#cfeefa']   # make_watch_scenes.py, day
INK = '#2a2a36'                                       # the egg's outline in the app
SHELL, SHELL_SHADE, SHELL_LIGHT = '#fbf6e6', '#e3d8bc', '#ffffff'
SPOT, SPOT_DARK = '#58b868', '#3f8a3c'                # common egg spots
HORIZON = 22                                          # first ground row


def rgb(h):
    h = h.lstrip('#')
    return tuple(int(h[i:i + 2], 16) for i in (0, 2, 4)) + (255,)


class Canvas:
    def __init__(self):
        self.img = Image.new('RGBA', (N, N))
        self.px = self.img.load()

    def set(self, x, y, c):
        if 0 <= x < N and 0 <= y < N:
            self.px[x, y] = rgb(c)

    def get(self, x, y):
        return self.px[x, y]


def sky(cv):
    """Four flat bands, lightest at the horizon, with a checkered row between."""
    edges = [0, 8, 14, 18, HORIZON]
    for b, c in enumerate(SKY):
        for y in range(edges[b], edges[b + 1]):
            for x in range(N):
                cv.set(x, y, c)
        if b:
            for x in range(0, N, 2):
                cv.set(x + (edges[b] % 2), edges[b], SKY[b - 1])


def disc(cv, cx, cy, r, c):
    for y in range(N):
        for x in range(N):
            if (x + 0.5 - cx) ** 2 + (y + 0.5 - cy) ** 2 <= r * r:
                cv.set(x, y, c)


def sun(cv):
    disc(cv, 8.0, 8.0, 3.6, '#fff2a8')
    disc(cv, 8.0, 8.0, 2.9, '#ffe066')
    cv.set(7, 6, '#fff7c8'); cv.set(6, 7, '#fff7c8')


def cloud(cv, x0, y0):
    rows = ['  ###   ',
            ' #####  ',
            '########']
    for dy, row in enumerate(rows):
        for dx, ch in enumerate(row):
            if ch == '#':
                cv.set(x0 + dx, y0 + dy, '#ffffff' if dy < 2 else '#e4f3fb')


def hills(cv):
    for x in range(N):
        far = HORIZON - 3 + round(1.6 * math.sin(x / 5.0 + 1.0))
        for y in range(far, HORIZON):
            cv.set(x, y, '#9fcde0' if y == far else '#7fb7d0')
        near = HORIZON - 1 + round(1.2 * math.sin(x / 4.0 + 3.0))
        for y in range(near, HORIZON + 1):
            cv.set(x, y, '#8fcb6a' if y == near else '#6fae55')


def ground(cv):
    for y in range(HORIZON + 1, N):
        for x in range(N):
            # light grass near the horizon, darker towards the bottom, dithered
            t = (y - HORIZON) / (N - HORIZON)
            cv.set(x, y, '#58a842' if t * 16 > BAYER4[y % 4][x % 4] + 4 else '#6cbf4e')
    for x, y in [(3, 27), (27, 25), (24, 30), (6, 30)]:      # tufts
        cv.set(x, y, '#8fd46a'); cv.set(x - 1, y + 1, '#4f9a3c'); cv.set(x + 1, y + 1, '#4f9a3c')
    for x, y, c in [(4, 24, '#f7d84a'), (28, 28, '#e8586a'), (9, 28, '#f6f2e8')]:   # flowers
        for dx, dy in [(0, -1), (-1, 0), (1, 0), (0, 1)]:
            cv.set(x + dx, y + dy, c)
        cv.set(x, y, '#f7a83a')


# the egg: narrower at the top, like EggShape in the app
EX, EY, EA, EB = 16.0, 17.0, 6.0, 8.4      # centre, half width, half height


def inside(x, y):
    u = (y + 0.5 - EY) / EB                 # -1 top .. 1 bottom
    if abs(u) > 1:
        return False
    half = EA * math.sqrt(1 - u * u) * (1 + 0.14 * u)
    return abs(x + 0.5 - EX) <= half


def egg(cv):
    # shadow on the grass
    for y in range(N):
        for x in range(N):
            if ((x + 0.5 - EX) / 7.4) ** 2 + ((y + 0.5 - (EY + EB - 0.4)) / 1.7) ** 2 <= 1:
                cv.set(x, y, '#4f9a3c')
    cells = {(x, y) for y in range(N) for x in range(N) if inside(x, y)}
    for x, y in cells:
        # light from the top left: shade the lower right rim, highlight the upper left
        dx, dy = (x + 0.5 - EX) / EA, (y + 0.5 - EY) / EB
        c = SHELL
        if dx * 0.7 + dy * 0.7 > 0.62:
            c = SHELL_SHADE
        cv.set(x, y, c)
    for x, y in [(13, 11), (12, 12), (12, 13)]:
        cv.set(x, y, SHELL_LIGHT)
    # spots, clipped to the shell; a darker rim on their lower right
    for sx, sy, r in [(18.2, 12.6, 1.9), (13.0, 18.0, 1.7), (17.8, 21.2, 2.2), (21.4, 17.2, 1.1)]:
        for x, y in cells:
            d = (x + 0.5 - sx) ** 2 + (y + 0.5 - sy) ** 2
            if d <= r * r:
                rim = (x + 0.5 - sx) + (y + 0.5 - sy) > r * 0.9
                cv.set(x, y, SPOT_DARK if rim else SPOT)
    # outline: every outside pixel touching the shell
    for y in range(N):
        for x in range(N):
            if (x, y) not in cells and any((x + dx, y + dy) in cells
                                           for dx, dy in [(1, 0), (-1, 0), (0, 1), (0, -1)]):
                cv.set(x, y, INK)


def draw():
    cv = Canvas()
    sky(cv)
    sun(cv)
    cloud(cv, 21, 7)
    cloud(cv, -2, 15)
    hills(cv)
    ground(cv)
    egg(cv)
    return cv.img


def main():
    small = draw()
    big = small.resize((N * SCALE, N * SCALE), Image.NEAREST).convert('RGB')   # icons: no alpha
    big.save(OUT)
    print('wrote', os.path.relpath(OUT))
    if '--preview' in sys.argv:
        out = sys.argv[sys.argv.index('--preview') + 1]
        mask = Image.new('L', big.size, 0)
        ImageDraw.Draw(mask).ellipse((0, 0, big.width - 1, big.height - 1), fill=255)
        prev = Image.new('RGB', big.size, (0, 0, 0))
        prev.paste(big, (0, 0), mask)
        sizes = [prev.resize((s, s), Image.LANCZOS) for s in (512, 100, 58)]
        sheet = Image.new('RGB', (512 + 100 + 58 + 60, 512), (0, 0, 0))
        x = 0
        for im in sizes:
            sheet.paste(im, (x, (512 - im.height) // 2)); x += im.width + 30
        sheet.save(out)
        print('preview', out)


if __name__ == '__main__':
    main()
