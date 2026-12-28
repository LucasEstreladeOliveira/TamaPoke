#!/usr/bin/env python3
"""The Pokémon as the game's own boxes draw them, for the screensaver (screensaver/).

  python3 tools/box_icons.py --out ~/.local/share/tamapoke-pc-screen/pack

Writes icons.pak: each species' two 32x32 poses, keyed "0054", in the format of
sprites.pak but starting with 'I', so they all move in step. Up to #649 they are Black and White's (PokeAPI's copy); the later
Pokémon, which those games don't have, come from pokeemerald-expansion, drawn at
the same size in the same style. Like the game's, they don't show shininess.
"""
import argparse
import concurrent.futures
import os
import re
import struct
import sys
import time
import urllib.request

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(os.path.dirname(HERE), 'link'))
import png
from esp32_pack import SPECIES, write_pak

GEN5 = ('https://raw.githubusercontent.com/PokeAPI/sprites/d7b009d97244ac1454f6ef44ed808ad5b9f8edab/'
        'sprites/pokemon/versions/generation-v/icons/animated/')
LATER = 'https://raw.githubusercontent.com/rh-hideout/pokeemerald-expansion/2055c608d21511b5937f73c437a899497ea6ff08/'
SIZE = 32
POSE = 10   # 1/60 s each pose stays (the 0.17 s of the game's icons)


def fetch(url):
    for wait in (1, 3, None):
        try:
            with urllib.request.urlopen(url, timeout=20) as r:
                return r.read()
        except OSError as e:
            if wait is None or getattr(e, 'code', 0) == 404:
                raise SystemExit(f'{url}: {e}')
            time.sleep(wait)


def poses(data):
    """An animated PNG -> its frames, each as SIZE rows of RGBA."""
    chunk = lambda kind, body: struct.pack('>I', len(body)) + kind + body + b'\0' * 4   # png.decode skips the CRC
    pos, ihdr, shared, frames = 8, b'', b'', []
    while pos < len(data):
        n, kind = struct.unpack_from('>I4s', data, pos)
        body = data[pos + 8:pos + 8 + n]
        pos += 12 + n
        if kind == b'IHDR':
            ihdr = body
        elif kind in (b'PLTE', b'tRNS'):
            shared += chunk(kind, body)
        elif kind == b'fcTL':
            frames.append((struct.unpack('>IIIIIHHBB', body), []))
        elif kind == b'IDAT':
            frames[-1][1].append(body)
        elif kind == b'fdAT':
            frames[-1][1].append(body[4:])
    out, clear = [], [[(0, 0, 0, 0)] * SIZE for _ in range(SIZE)]
    under = clear
    for (_, w, h, x, y, _, _, dispose, blend), idat in frames:
        head = struct.pack('>II', w, h) + ihdr[8:]
        _, _, part = png.decode(data[:8] + chunk(b'IHDR', head) + shared + chunk(b'IDAT', b''.join(idat)))
        rows = [list(row) for row in under]
        for j, row in enumerate(part):
            for i, p in enumerate(row):
                if blend == 0 or p[3] >= 128:
                    rows[y + j][x + i] = p
        out.append(rows)
        under = clear if dispose == 1 else rows
    return out


def icon(n, names):
    if n <= 649:
        frames = poses(fetch(f'{GEN5}{n}.png'))
    else:
        data = fetch(f'{LATER}graphics/pokemon/{names[n]}/icon.png')
        _, _, rows = png.decode(data)
        # one pose above the other; the palette's first colour is the background
        back = tuple(data[data.index(b'PLTE') + 4:][:3])
        rows = [[(*p[:3], 0 if tuple(p[:3]) == back else 255) for p in row] for row in rows]
        frames = [rows[:SIZE], rows[SIZE:]]
    if len(frames) != 2 or any(len(f) != SIZE or len(f[0]) != SIZE for f in frames):
        raise SystemExit(f'#{n}: not two poses of {SIZE}x{SIZE}')
    return f'{n:04d}', b'I' + bytes([SIZE, SIZE, 2, POSE, POSE]) + b''.join(map(png.to_ds, frames))


def main():
    ap = argparse.ArgumentParser(description=__doc__.split('\n\n')[0])
    ap.add_argument('--out', required=True, help="the screensaver's pack folder")
    args = ap.parse_args()
    dex = fetch(LATER + 'include/constants/pokedex.h').decode()
    names = [m.lower() for m in re.findall(r'^\s*NATIONAL_DEX_(\w+),', dex, re.M)]   # 0 is NONE
    if names[SPECIES] != 'pecharunt':
        raise SystemExit('pokedex.h is not in the order expected')
    with concurrent.futures.ThreadPoolExecutor(16) as pool:
        icons = list(pool.map(lambda n: icon(n, names), range(1, SPECIES + 1)))
    os.makedirs(args.out, exist_ok=True)
    write_pak(os.path.join(args.out, 'icons.pak'), icons)
    print(f'{len(icons)} icons in {args.out}')


if __name__ == '__main__':
    main()
