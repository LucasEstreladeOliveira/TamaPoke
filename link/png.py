"""Just enough PNG for TamaPoke Link (standard library only): decode a PNG to
RGBA rows, scale it, and turn it into the DS's 15-bit colour.

Used for the Pokémon portraits the DSi app shows (PMD SpriteCollab, the same
ones the page and the watch use) and by tools/make_ds_font.py.
"""
import struct
import zlib


class PNGError(ValueError):
    pass


def decode(data):
    """PNG bytes -> (width, height, rows of [(r, g, b, a), ...]). 8-bit or palette
    images (bit depths 1-8), grey, RGB, grey+alpha, RGBA; not interlaced."""
    if data[:8] != b'\x89PNG\r\n\x1a\n':
        raise PNGError('not a PNG')
    pos, idat, plte, trns = 8, [], None, None
    w = h = depth = ctype = None
    while pos < len(data):
        n, kind = struct.unpack_from('>I4s', data, pos)
        body = data[pos + 8:pos + 8 + n]
        pos += 12 + n
        if kind == b'IHDR':
            w, h, depth, ctype, _, _, interlace = struct.unpack('>IIBBBBB', body)
            if interlace:
                raise PNGError('interlaced PNG')
        elif kind == b'PLTE':
            plte = [tuple(body[i:i + 3]) for i in range(0, len(body), 3)]
        elif kind == b'tRNS':
            trns = body
        elif kind == b'IDAT':
            idat.append(body)
        elif kind == b'IEND':
            break
    if w is None:
        raise PNGError('no header')
    channels = {0: 1, 2: 3, 3: 1, 4: 2, 6: 4}[ctype]
    if depth == 16 or (depth < 8 and ctype not in (0, 3)):
        raise PNGError('unsupported PNG depth')
    raw = zlib.decompress(b''.join(idat))
    stride = (w * channels * depth + 7) // 8
    bpp = max(1, channels * depth // 8)
    rows, prev, i = [], bytearray(stride), 0
    for _ in range(h):
        f = raw[i]
        line = bytearray(raw[i + 1:i + 1 + stride])
        i += 1 + stride
        for x in range(stride):
            a = line[x - bpp] if x >= bpp else 0
            b = prev[x]
            c = prev[x - bpp] if x >= bpp else 0
            if f == 1:
                line[x] = (line[x] + a) & 255
            elif f == 2:
                line[x] = (line[x] + b) & 255
            elif f == 3:
                line[x] = (line[x] + (a + b) // 2) & 255
            elif f == 4:
                p = a + b - c
                pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
                line[x] = (line[x] + (a if pa <= pb and pa <= pc else b if pb <= pc else c)) & 255
        prev = line
        if depth < 8:
            per = 8 // depth
            vals = [(line[x // per] >> (8 - depth * (x % per + 1))) & ((1 << depth) - 1) for x in range(w)]
        else:
            vals = list(line)
        px = []
        for x in range(w):
            if ctype == 3:
                k = vals[x]
                r, g, b = plte[k]
                px.append((r, g, b, trns[k] if trns and k < len(trns) else 255))
            elif ctype == 0:
                v = vals[x] * 255 // ((1 << depth) - 1)
                px.append((v, v, v, 255))
            elif ctype == 4:
                px.append((vals[2 * x], vals[2 * x], vals[2 * x], vals[2 * x + 1]))
            elif ctype == 2:
                px.append((vals[3 * x], vals[3 * x + 1], vals[3 * x + 2], 255))
            else:
                px.append(tuple(vals[4 * x:4 * x + 4]))
        rows.append(px)
    return w, h, rows


def scale(rows, w, h, nw, nh):
    """Area-average resize (alpha-weighted, so edges don't go dark)."""
    out = []
    for y in range(nh):
        y0, y1 = y * h / nh, (y + 1) * h / nh
        line = []
        for x in range(nw):
            x0, x1 = x * w / nw, (x + 1) * w / nw
            r = g = b = a = tot = 0.0
            for sy in range(int(y0), min(h, int(y1 + 0.999))):
                fy = min(y1, sy + 1) - max(y0, sy)
                for sx in range(int(x0), min(w, int(x1 + 0.999))):
                    f = fy * (min(x1, sx + 1) - max(x0, sx))
                    pr, pg, pb, pa = rows[sy][sx]
                    wa = f * pa
                    r += pr * wa
                    g += pg * wa
                    b += pb * wa
                    a += wa
                    tot += f
            line.append((round(r / a), round(g / a), round(b / a), round(a / tot)) if a else (0, 0, 0, 0))
        out.append(line)
    return out


def to_ds(rows):
    """RGBA rows -> DS 15-bit colour, little-endian u16s (bit 15 set = opaque)."""
    out = bytearray()
    for line in rows:
        for r, g, b, a in line:
            v = ((r >> 3) | (g >> 3) << 5 | (b >> 3) << 10 | 0x8000) if a >= 128 else 0
            out += struct.pack('<H', v)
    return bytes(out)
