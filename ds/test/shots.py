#!/usr/bin/env python3
"""Turn the host harness's screen dumps (top + bottom, DS 15-bit) into PNGs
shaped like a DSi: top screen over bottom screen, at 2x.

  python3 ds/test/shots.py <dir>     # every NAME.bin in dir -> NAME.png
"""
import glob
import os
import struct
import sys
import zlib

W, H, S, GAP = 256, 192, 2, 12


def write_png(path, w, h, rows):
    def chunk(t, d):
        return struct.pack('>I', len(d)) + t + d + struct.pack('>I', zlib.crc32(t + d) & 0xffffffff)
    raw = b''.join(b'\x00' + bytes(r) for r in rows)
    with open(path, 'wb') as f:
        f.write(b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', w, h, 8, 2, 0, 0, 0))
                + chunk(b'IDAT', zlib.compress(raw)) + chunk(b'IEND', b''))


def convert(src):
    data = open(src, 'rb').read()
    vals = struct.unpack(f'<{W * H * 2}H', data)
    rows = []
    for screen in range(2):
        for y in range(H):
            line = []
            for x in range(W):
                v = vals[screen * W * H + y * W + x]
                rgb = ((v & 31) * 255 // 31, (v >> 5 & 31) * 255 // 31, (v >> 10 & 31) * 255 // 31)
                line += list(rgb) * S
            rows += [line] * S
        if screen == 0:
            rows += [[30, 30, 34] * W * S] * GAP
    write_png(src[:-4] + '.png', W * S, (H * 2) * S + GAP, rows)


for f in sorted(glob.glob(os.path.join(sys.argv[1], '*.bin'))):
    convert(f)
    print(f[:-4] + '.png')
