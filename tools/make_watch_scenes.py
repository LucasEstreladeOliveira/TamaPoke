#!/usr/bin/env python3
"""Draw the Apple Watch app's habitats as pixel art (original artwork).

Six biomes (the board's: 0 meadow, 1 beach, 2 forest, 3 volcano, 4 mountain,
5 snow) x three lights (day, dusk, night). Each scene is two PNGs:

  watch/Resources/Scenes/<biome>_<light>.png         sky + scenery + ground
  watch/Resources/Scenes/<biome>_<light>_clouds.png  a tileable strip that drifts

The canvas is W x H pixels and the app draws one pixel as 2x2 points, the same
size a sprite pixel has at the sprites' usual zoom, so scene and creatures
share one pixel grid. Scenes are bottom-aligned on screen; the ground line is
GROUND rows above the bottom (keep in sync with SceneArt in SceneBackground.swift).

  python3 tools/make_watch_scenes.py            # all scenes
  python3 tools/make_watch_scenes.py --preview out.png   # also a contact sheet
"""
import math
import os
import random
import sys

from PIL import Image

W, H = 112, 144          # covers the largest watch (Ultra: 205 x 251 pt) at 2 pt a pixel
GROUND = 38              # ground line: rows above the bottom edge
GY = H - GROUND          # first ground row
CLOUD_W, CLOUD_H = 224, 40
CLOUD_Y = 30             # where the strip sits in the scene (SceneArt.cloudY)
OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'watch', 'Resources', 'Scenes')

BIOMES = ['meadow', 'beach', 'forest', 'volcano', 'mountain', 'snow']
LIGHTS = ['day', 'dusk', 'night']

GLOW = {'#ff7a2a', '#ffc050', '#ffb040', '#ff9a3a', '#ffd060'}
BAYER4 = [[0, 8, 2, 10], [12, 4, 14, 6], [3, 11, 1, 9], [15, 7, 13, 5]]


def hexc(h):
    h = h.lstrip('#')
    return (int(h[0:2], 16), int(h[2:4], 16), int(h[4:6], 16), 255)


def mix(a, b, t):
    return tuple(round(a[i] + (b[i] - a[i]) * t) for i in range(3)) + (255,)


class Canvas:
    def __init__(self, w, h, light):
        self.w, self.h = w, h
        self.im = Image.new('RGBA', (w, h), (0, 0, 0, 0))
        self.px = self.im.load()
        self.light = light

    # light: every colour goes through here, so one palette makes all three scenes.
    # GLOW colours (lava, embers) give off their own light and skip it.
    def c(self, col):
        if isinstance(col, str) and col.lower() in GLOW:
            return hexc(col)
        col = hexc(col) if isinstance(col, str) else col
        if self.light == 'dusk':
            col = mix(col, (236, 120, 96), 0.22)
            col = mix(col, (40, 30, 70), 0.18)
        elif self.light == 'night':
            col = mix(col, (14, 20, 52), 0.62)
        return col

    def set(self, x, y, col):
        if 0 <= x < self.w and 0 <= y < self.h:
            self.px[x, y] = self.c(col)

    def rect(self, x0, y0, x1, y1, col):
        for y in range(max(0, y0), min(self.h, y1)):
            for x in range(max(0, x0), min(self.w, x1)):
                self.px[x, y] = self.c(col)

    def dither_rows(self, y0, y1, a, b):
        """Vertical ramp from a to b with ordered dithering (two colours only)."""
        n = max(1, y1 - y0)
        for y in range(y0, y1):
            t = (y - y0) / n * 16
            for x in range(self.w):
                self.set(x, y, b if BAYER4[y % 4][x % 4] < t else a)

    def disc(self, cx, cy, r, col, ry=None):
        ry = ry or r
        for y in range(int(cy - ry) - 1, int(cy + ry) + 2):
            for x in range(int(cx - r) - 1, int(cx + r) + 2):
                if ((x + 0.5 - cx) / r) ** 2 + ((y + 0.5 - cy) / ry) ** 2 <= 1:
                    self.set(x, y, col)

    def ridge(self, ys, fill, top=None, outline=None):
        """Fill below a skyline ys[x]; optional 1px highlight and outline."""
        for x in range(self.w):
            y0 = int(ys[x])
            for y in range(y0, self.h):
                self.set(x, y, fill)
            if top:
                self.set(x, y0, top)
            if outline:
                prev = int(ys[x - 1]) if x else y0
                nxt = int(ys[x + 1]) if x + 1 < self.w else y0
                for y in range(min(y0, prev, nxt), y0):
                    pass
                self.set(x, y0 - 1 if top is None else y0 - 1, None) if False else None


# ---------------------------------------------------------------- shared pieces

SKIES = {
    'day':   ['#5fb4ef', '#84c9f4', '#a9dcf7', '#cfeefa'],
    'dusk':  ['#3b3f86', '#7a5aa0', '#d98a8a', '#f6c08a'],
    'night': ['#070b24', '#0e1640', '#18235a', '#243273'],
}
VOLCANO_SKIES = {
    'day':   ['#c9603f', '#e08a52', '#f0b070', '#f7d29a'],
    'dusk':  ['#4a2350', '#8e3a4a', '#d0643e', '#f09a50'],
    'night': ['#0c0614', '#1e0c22', '#3a1426', '#5a1e22'],
}
SNOW_SKIES = {
    'day':   ['#8fb9da', '#a9cbe5', '#c4dcee', '#e0edf6'],
    'dusk':  ['#4a4a8a', '#8a73a6', '#d8a0a8', '#f2cfb0'],
    'night': ['#060a22', '#0d1640', '#16225a', '#22306e'],
}


def sky(cv, palette, light):
    cols = palette[light]
    # raw colours: the sky palettes are already per light, skip the light filter
    saved, cv.light = cv.light, 'day'
    bands = [0, 34, 62, 86]
    for i in range(len(cols) - 1):
        cv.dither_rows(bands[i], bands[i + 1], cols[i], cols[i + 1])
    cv.rect(0, bands[-1], cv.w, GY, cols[-1])
    cv.light = saved


SUN_Y = 54               # low enough to clear the clock and the needs bar on screen


def sun_moon(cv, light, x=24, y=SUN_Y):
    saved, cv.light = cv.light, 'day'
    if light == 'day':
        cv.disc(x, y, 7, '#fff2a8')
        cv.disc(x, y, 6, '#ffe066')
        cv.disc(x - 2, y - 2, 2, '#fff7c8')
    elif light == 'dusk':
        cv.disc(x, y + 22, 9, '#ffb060')
        cv.disc(x, y + 22, 8, '#ff8a3c')
    else:
        cv.disc(x, y, 6, '#f4f1d8')
        cv.disc(x + 3, y - 2, 6, None) if False else None
        for yy in range(y - 7, y + 8):
            for xx in range(x - 7, x + 8):
                if ((xx + 0.5 - x - 3) / 5.5) ** 2 + ((yy + 0.5 - y + 2) / 5.5) ** 2 <= 1:
                    # crescent: take the sky colour back
                    if 0 <= xx < cv.w and 0 <= yy < cv.h and cv.px[xx, yy][:3] == hexc('#f4f1d8')[:3]:
                        cv.px[xx, yy] = cv.px[min(cv.w - 1, xx + 9), yy]
        rnd = random.Random(7)
        for _ in range(38):
            sx, sy = rnd.randrange(cv.w), rnd.randrange(GY - 30)
            cv.set(sx, sy, '#ffffff' if rnd.random() < 0.4 else '#9fb0e0')
        for sx, sy in [(70, 14), (96, 30), (48, 22)]:
            for dx, dy in [(0, 0), (1, 0), (-1, 0), (0, 1), (0, -1)]:
                cv.set(sx + dx, sy + dy, '#ffffff' if (dx, dy) == (0, 0) else '#c8d4ff')
    cv.light = saved


def wave(x, period, amp, phase=0.0):
    return amp * math.sin(2 * math.pi * x / period + phase)


def hills(cv, base, amps, fill, top, seed):
    rnd = random.Random(seed)
    ph = [rnd.random() * 6 for _ in amps]
    ys = []
    for x in range(cv.w):
        y = base
        for (period, amp), p in zip(amps, ph):
            y += wave(x, period, amp, p)
        ys.append(y)
    for x in range(cv.w):
        y0 = int(round(ys[x]))
        for y in range(y0, GY):
            cv.set(x, y, fill)
        cv.set(x, y0, top)
    return ys


def ground(cv, top, fill, dark, light_col, seed, speck=None, specks=40):
    cv.rect(0, GY, cv.w, cv.h, fill)
    for x in range(cv.w):
        cv.set(x, GY, top)
        cv.set(x, GY + 1, light_col if x % 3 else top)
    # darker rows toward the bottom, dithered
    for y in range(GY + 2, cv.h):
        t = (y - GY) / GROUND * 16
        for x in range(cv.w):
            if BAYER4[y % 4][x % 4] < t * 0.6:
                cv.set(x, y, dark)
    rnd = random.Random(seed)
    if speck:
        for _ in range(specks):
            x, y = rnd.randrange(cv.w), rnd.randrange(GY + 3, cv.h)
            cv.set(x, y, speck)


def tuft(cv, x, y, col, hi):
    for dx, dy in [(-1, 0), (1, 0), (0, -1), (-2, -1), (2, -1)]:
        cv.set(x + dx, y + dy, col)
    cv.set(x, y - 2, hi)


def round_tree(cv, x, y, r, leaf, leaf_hi, leaf_dk, trunk):
    cv.rect(x - 1, y - 2, x + 1, y + r, trunk)
    cv.disc(x, y - r, r, leaf_dk)
    cv.disc(x - 0.5, y - r - 0.5, r - 1, leaf)
    cv.disc(x - r * 0.35, y - r * 1.35, max(1, r * 0.35), leaf_hi)


def pine(cv, x, y, h, leaf, leaf_dk, trunk, snow=None):
    cv.rect(x, y - 2, x + 1, y + 1, trunk)
    for i in range(h):
        half = 1 + i * 3 // 5
        yy = y - h - 1 + i
        for dx in range(-half, half + 1):
            col = leaf_dk if dx > 0 else leaf
            if snow and (i % 4 == 0 or i < 2) and abs(dx) < half:
                col = snow
            cv.set(x + dx, yy, col)


def clouds(light, seed, puff='#ffffff', shade='#d6e6f4', count=5, alpha_night=True):
    cv = Canvas(CLOUD_W, CLOUD_H, light)
    rnd = random.Random(seed)
    for i in range(count):
        cx = i * CLOUD_W // count + rnd.randrange(8, 30)
        cy = rnd.randrange(12, 26)
        n = rnd.randrange(3, 5)
        for k in range(n):
            ox = (k - n / 2) * 5 + rnd.randrange(-1, 2)
            r = rnd.choice([4, 5, 6])
            for wrap in (0, CLOUD_W, -CLOUD_W):
                cv.disc(cx + ox + wrap, cy - (3 if k in (1, 2) else 0), r, shade)
        for k in range(n):
            ox = (k - n / 2) * 5
            for wrap in (0, CLOUD_W, -CLOUD_W):
                cv.disc(cx + ox + wrap - 0.5, cy - 1 - (3 if k in (1, 2) else 0), max(3, 4), puff)
        for wrap in (0, CLOUD_W, -CLOUD_W):
            for x in range(-10, 12):
                cv.set(cx + x + wrap, cy + 4, None) if False else None
    if light == 'night':  # faint clouds at night
        px = cv.im.load()
        for y in range(CLOUD_H):
            for x in range(CLOUD_W):
                r, g, b, a = px[x, y]
                if a:
                    px[x, y] = (r, g, b, 150)
    return cv.im


# ---------------------------------------------------------------- the biomes

def meadow(cv, light):
    sky(cv, SKIES, light)
    sun_moon(cv, light)
    hills(cv, 82, [(70, 5), (31, 2)], '#7fb7d0', '#9fcde0', 1)         # far blue hills
    hills(cv, 92, [(56, 4), (23, 2)], '#6fae55', '#8fcb6a', 2)
    for x, y, r in [(14, 93, 4), (30, 95, 3), (84, 92, 5), (100, 94, 3)]:
        round_tree(cv, x, y, r, '#3f8a3c', '#6cb85a', '#2c6a30', '#6a4a2a')
    hills(cv, 100, [(44, 3), (17, 1)], '#5fa046', '#7cc05a', 3)
    ground(cv, '#4f9a3c', '#6cbf4e', '#58a842', '#8fd46a', 4)
    rnd = random.Random(5)
    for _ in range(14):
        tuft(cv, rnd.randrange(2, cv.w - 2), rnd.randrange(GY + 5, cv.h - 2), '#4f9a3c', '#8fd46a')
    for _ in range(10):
        x, y = rnd.randrange(2, cv.w - 2), rnd.randrange(GY + 4, cv.h - 2)
        col = rnd.choice(['#f6f2e8', '#f7d84a', '#e8586a'])
        for dx, dy in [(0, -1), (-1, 0), (1, 0), (0, 1)]:
            cv.set(x + dx, y + dy, col)
        cv.set(x, y, '#f7a83a')


def beach(cv, light):
    sky(cv, SKIES, light)
    sun_moon(cv, light, x=26)
    # sea
    sea_top = 90
    cv.rect(0, sea_top, cv.w, GY, '#2f7fc0')
    cv.dither_rows(sea_top, GY, '#2a70b0', '#45a2d8')
    rnd = random.Random(11)
    for _ in range(18):
        x, y = rnd.randrange(cv.w), rnd.randrange(sea_top + 2, GY - 1)
        for dx in range(rnd.randrange(2, 5)):
            cv.set(x + dx, y, '#bfe6f6')
    # little island on the horizon
    cv.disc(86, sea_top + 1, 9, '#4f8a4a', ry=4)
    cv.rect(77, sea_top + 1, 96, sea_top + 3, '#3f7a3c')
    for x in range(cv.w):
        cv.set(x, sea_top, '#d8f2fb')
    # surf line
    for x in range(cv.w):
        if (x // 3) % 2 == 0:
            cv.set(x, GY - 1, '#f4fbff')
    ground(cv, '#e8cf8a', '#f2dc9c', '#e3c27c', '#fbedc0', 12, speck='#c9a564', specks=50)
    for x, y in [(20, GY + 14), (74, GY + 22), (96, GY + 9)]:  # shells
        cv.set(x, y, '#f7e6e0'); cv.set(x + 1, y, '#e8a8a0'); cv.set(x, y - 1, '#f7e6e0')
    # palm on the right
    px0, py0 = 100, GY + 2
    for i in range(30):
        x = px0 - int(i * i / 120)
        cv.set(x, py0 - i, '#8a6236' if i % 3 else '#6e4a26')
        cv.set(x + 1, py0 - i, '#6e4a26')
    tx, ty = px0 - 7, py0 - 30
    for ang in [200, 235, 270, 305, 340, 20]:
        for k in range(1, 13):
            a = math.radians(ang)
            x = tx + math.cos(a) * k
            y = ty + math.sin(a) * k * 0.6 + (k * k) / 28
            cv.set(int(x), int(y), '#3f8a3c' if k % 2 else '#2f6e30')
            cv.set(int(x), int(y) + 1, '#2f6e30')
    cv.disc(tx, ty + 1, 2, '#6e4a26')


def forest(cv, light):
    sky(cv, SKIES, light)
    sun_moon(cv, light, x=22)
    rnd = random.Random(21)
    for row, (base, h0, leaf, dk) in enumerate([(84, 14, '#5c9a7a', '#4c8a6a'),
                                                (94, 18, '#3e7a4a', '#2e6a3c'),
                                                (104, 22, '#2c6436', '#1f4e2a')]):
        x = -4 + rnd.randrange(4)
        while x < cv.w + 6:
            h = h0 + rnd.randrange(-3, 4)
            pine(cv, x, base + rnd.randrange(-2, 3), h, leaf, dk, '#4a3220')
            x += rnd.randrange(7, 12)
        cv.rect(0, base + 1, cv.w, GY, dk)
    ground(cv, '#2f6a2c', '#4a8a3a', '#3c7a32', '#62a24a', 22)
    for _ in range(12):
        tuft(cv, rnd.randrange(2, cv.w - 2), rnd.randrange(GY + 5, cv.h - 2), '#2f6a2c', '#62a24a')
    for x, y in [(16, GY + 12), (88, GY + 18), (60, GY + 24)]:  # mushrooms
        cv.disc(x, y - 2, 2.5, '#d8483a', ry=1.6)
        cv.set(x - 1, y - 3, '#f6f2e8'); cv.set(x + 1, y - 2, '#f6f2e8')
        cv.rect(x, y - 1, x + 1, y + 1, '#f0e6d0')
    for _ in range(8):  # fallen leaves
        cv.set(rnd.randrange(cv.w), rnd.randrange(GY + 3, cv.h), rnd.choice(['#d8a03a', '#c8602e']))


def volcano(cv, light):
    sky(cv, VOLCANO_SKIES, light)
    rnd = random.Random(31)
    # the cone
    hills(cv, 88, [(50, 4), (21, 2)], '#7a4a3a', '#8e5a44', 30)  # far ridge
    cx, top = 70, 58
    for y in range(top, GY):
        half = 5 + (y - top) * 0.7
        for x in range(int(cx - half), int(cx + half) + 1):
            shade = '#5a3226' if x < cx - half * 0.2 else '#47261e'
            cv.set(x, y, shade)
        cv.set(int(cx - half), y, '#7a4630')
    cv.rect(cx - 5, top - 1, cx + 6, top + 2, '#ff9a3a')
    cv.rect(cx - 4, top - 2, cx + 5, top - 1, '#ffd060')
    for sx, length in [(-2, 18), (2, 24), (4, 11)]:  # lava streaks
        x = cx + sx
        for i in range(length):
            x += rnd.choice([-1, 0, 0, 1]) * (1 if i % 3 == 0 else 0)
            cv.set(x, top + 2 + i, '#ff7a2a' if i % 4 else '#ffc050')
    # smoke
    for i, (ox, oy, r) in enumerate([(0, -5, 3), (-3, -10, 4), (1, -16, 5), (-2, -23, 5)]):
        cv.disc(cx + ox, top + oy, r, '#7a6a66' if i % 2 else '#8a7a74')
    hills(cv, 98, [(40, 3), (19, 2)], '#3a221c', '#5a3226', 32)
    ground(cv, '#2a1814', '#3e2620', '#33201a', '#5a3a2a', 33, speck='#6a4a38', specks=40)
    for _ in range(6):  # glowing cracks
        x, y = rnd.randrange(4, cv.w - 8), rnd.randrange(GY + 4, cv.h - 2)
        for k in range(rnd.randrange(3, 7)):
            cv.set(x + k, y + (k % 3 == 1), '#ff7a2a' if k % 2 else '#ffb040')
    for _ in range(14):  # embers in the air
        cv.set(rnd.randrange(cv.w), rnd.randrange(20, GY - 6), '#ffb040')


def mountain(cv, light):
    sky(cv, SKIES, light)
    sun_moon(cv, light, x=22)
    def peaks(base, spec, fill, shade, snow_rows):
        for (px, ph, half) in spec:
            for y in range(base - ph, GY):
                w = (y - (base - ph)) * half / ph
                for x in range(int(px - w), int(px + w) + 1):
                    col = shade if x > px else fill
                    if y < base - ph + snow_rows and abs(x - px) < w:
                        col = '#f4f8fb' if x <= px else '#cfdbe6'
                    cv.set(x, y, col)
    peaks(100, [(20, 52, 30), (64, 64, 34), (104, 46, 28)], '#8a9ab0', '#6e7e96', 12)
    peaks(104, [(-2, 30, 24), (44, 36, 26), (88, 30, 24)], '#6e8a7a', '#5a7466', 6)
    rnd = random.Random(41)
    x = 2
    while x < cv.w:
        pine(cv, x, GY + 1, 9 + rnd.randrange(4), '#3c6a48', '#2c5438', '#4a3220')
        x += rnd.randrange(9, 16)
    ground(cv, '#6a7a52', '#8a9a64', '#7a8a58', '#a4b27a', 42)
    for _ in range(10):  # stones
        x, y = rnd.randrange(2, cv.w - 3), rnd.randrange(GY + 4, cv.h - 2)
        cv.rect(x, y, x + 3, y + 2, '#8a8a8a')
        cv.rect(x, y, x + 2, y + 1, '#b0b0b0')
        cv.set(x + 2, y + 1, '#666666')


def snow(cv, light):
    sky(cv, SNOW_SKIES, light)
    sun_moon(cv, light, x=24)
    hills(cv, 84, [(64, 5), (27, 2)], '#c8d8e8', '#e8f0f8', 51)
    rnd = random.Random(52)
    for x in [6, 18, 30, 80, 92, 104]:
        pine(cv, x + rnd.randrange(-2, 3), 96 + rnd.randrange(-2, 3), 14 + rnd.randrange(-2, 4),
             '#3c6a5a', '#2c5448', '#4a3220', snow='#eef4fa')
    hills(cv, 98, [(46, 3), (21, 1)], '#d2e0ee', '#ffffff', 53)
    ground(cv, '#ffffff', '#eef4fa', '#c8d8ea', '#ffffff', 54, speck='#b4c8de', specks=40)
    for dx, dy, r in [(16, 10, 9), (92, 16, 11), (54, 24, 8)]:  # drifts with a shadow side
        cv.disc(dx + 1, GY + dy + 1, r, '#c8d8ea', ry=r * 0.35)
        cv.disc(dx, GY + dy, r, '#ffffff', ry=r * 0.35)
    cv.disc(70, GY + 9, 10, '#a8c8e8', ry=2.6)  # frozen pond
    cv.disc(70, GY + 8.5, 8, '#c4dcf2', ry=1.8)
    for k in range(4):
        cv.set(64 + k * 3, GY + 8, '#ffffff')
    for _ in range(14):  # sparkles
        x, y = rnd.randrange(cv.w), rnd.randrange(GY + 3, cv.h)
        cv.set(x, y, '#a8c8f0')


DRAW = [meadow, beach, forest, volcano, mountain, snow]
CLOUD_STYLE = {
    3: dict(puff='#8a7a74', shade='#6e605a', count=3),  # volcano: ash
    5: dict(puff='#ffffff', shade='#dce8f2', count=4),
}


def main():
    os.makedirs(OUT, exist_ok=True)
    sheet = Image.new('RGBA', ((W + 4) * len(BIOMES), (H + 4) * len(LIGHTS)), (255, 255, 255, 255))
    for bi, draw in enumerate(DRAW):
        for li, light in enumerate(LIGHTS):
            cv = Canvas(W, H, light)
            draw(cv, light)
            name = f'{BIOMES[bi]}_{light}'
            cv.im.save(os.path.join(OUT, name + '.png'))
            cl = clouds(light, 100 + bi, **CLOUD_STYLE.get(bi, {}))
            cl.save(os.path.join(OUT, name + '_clouds.png'))
            comp = cv.im.copy()
            comp.alpha_composite(cl.crop((0, 0, W, CLOUD_H)), (0, CLOUD_Y))
            sheet.paste(comp, (bi * (W + 4), li * (H + 4)))
    print(f'saved {len(BIOMES) * len(LIGHTS)} scenes in {os.path.normpath(OUT)}')
    if '--preview' in sys.argv:
        path = sys.argv[sys.argv.index('--preview') + 1]
        sheet.resize((sheet.width * 3, sheet.height * 3), Image.NEAREST).save(path)
        print('preview', path)


if __name__ == '__main__':
    main()
