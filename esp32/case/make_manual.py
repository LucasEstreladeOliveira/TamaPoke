#!/usr/bin/env python3
"""The pictures of the build manual (esp32/case/manual/): exploded views of
the case, the display, the board, the amplifier and the speaker, drawn from
make_case.py's own geometry, so they follow any change to it.

  python3 -m pip install --user manifold3d trimesh numpy pillow   # once
  python3 esp32/case/make_manual.py

A small z-buffer renderer: flat colours, soft light, dark outlines where parts
meet and edges turn, parts already in place drawn faded, and arrows for the
moves.
"""
import os
import sys

import numpy as np
from PIL import Image, ImageDraw

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import make_case as mc  # noqa: E402

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, 'manual')
SCREEN = os.path.join(HERE, '..', 'screen-preview.png')
SIZE = (1200, 900)          # each picture
SS = 2                      # drawn at twice the size, then halved: smooth edges
BG = np.array([255, 255, 255]) / 255
LINE = np.array([27, 33, 51]) / 255
ARROW = (240, 83, 45)
LIGHT = np.array([-0.45, -0.7, 0.75])
LIGHT /= np.linalg.norm(LIGHT)


def hexrgb(h):
    return np.array([int(h[i:i + 2], 16) for i in (1, 3, 5)]) / 255


def as_mesh(m):
    mm = m.to_mesh()
    v = np.asarray(mm.vert_properties)[:, :3].astype(float)
    f = np.asarray(mm.tri_verts).astype(int)
    return v, f


class Scene:
    def __init__(self, palette='game'):
        self.parts = mc.make(0.0)
        self.hw = mc.hardware()
        self.colours = {**mc.PALETTES[palette], **mc.HARDWARE_COLOURS}
        # the body with a window cut in its left wall, to see inside
        self.parts['body_cut'] = self.parts['body'] - mc.box(-1, mc.FRONT + 4, mc.Z0 + mc.FLOOR + 3, mc.WALL + 0.5,
                                                             mc.D - mc.WALL - 4, mc.Z0 + mc.H - 4, 2.0)
        self.colours['body_cut'] = self.colours['body']
        # and cut lengthwise past the board's ridge, keeping the floor: the right wall from inside
        self.parts['body_section'] = self.parts['body'] - mc.box(-1, -1, mc.Z0 + mc.FLOOR, mc.CX + mc.BOARD_W / 2 - 2.5,
                                                                 mc.D + 1, mc.Z0 + mc.H + 1)
        self.colours['body_section'] = self.colours['body']
        self.cache = {}

    def mesh(self, name):
        if name not in self.cache:
            m = self.parts[name] if name in self.parts else self.hw[name]
            self.cache[name] = as_mesh(m)
        return self.cache[name]

    def group(self, prefix):
        return [n for n in list(self.parts) + list(self.hw) if n == prefix or n.startswith(prefix + '_')]


def camera(az, el, target, dist):
    """az 0 looks from the front, 90 from the left, 180 from the back."""
    a, e = np.radians(az), np.radians(el)
    eye = np.array(target, float) + dist * np.array([-np.sin(a) * np.cos(e), -np.cos(a) * np.cos(e), np.sin(e)])
    f = np.array(target, float) - eye
    f /= np.linalg.norm(f)
    r = np.cross(f, [0, 0, 1.0])
    r /= np.linalg.norm(r)
    u = np.cross(r, f)
    return eye, r, u, f


def render(scene, items, az, el, arrows=(), fov=24, screen=False, dist=None):
    """items: [(name, offset, ghost)]; arrows: [(from, to)] in the scene's mm."""
    meshes = []
    for name, off, ghost in items:
        v, f = scene.mesh(name)
        meshes.append((name, v + np.asarray(off, float), f, ghost))
    allv = np.vstack([m[1] for m in meshes])
    target = (allv.min(0) + allv.max(0)) / 2
    span = np.linalg.norm(allv.max(0) - allv.min(0))
    dist = dist or span * 2.6
    eye, r, u, f = camera(az, el, target, dist)
    W, H = SIZE[0] * SS, SIZE[1] * SS
    foc = H / 2 / np.tan(np.radians(fov / 2))
    zb = np.full((H, W), np.inf)
    ids = np.full((H, W), -1, int)
    nrm = np.zeros((H, W, 3))
    col = np.zeros((H, W, 3))
    col[:] = BG
    ghost_of = []
    glass_id = None
    for k, (name, v, faces, ghost) in enumerate(meshes):
        if name == 'display_glass':
            glass_id = k
        ghost_of.append(ghost)
        rel = v - eye
        x, y, z = rel @ r, rel @ u, rel @ f
        sx = W / 2 + foc * x / z
        sy = H / 2 - foc * y / z
        base = hexrgb(scene.colours[name])
        tri = v[faces]
        n = np.cross(tri[:, 1] - tri[:, 0], tri[:, 2] - tri[:, 0])
        n /= np.linalg.norm(n, axis=1, keepdims=True) + 1e-12
        shade = 0.70 + 0.30 * np.clip(n @ LIGHT, 0, 1) - 0.08 * np.clip(-n[:, 2], 0, 1)
        for t, (i0, i1, i2) in enumerate(faces):
            if n[t] @ (tri[t, 0] - eye) >= 0:
                continue        # faces away
            xs, ys, zs = sx[[i0, i1, i2]], sy[[i0, i1, i2]], z[[i0, i1, i2]]
            x0, x1 = max(int(np.floor(xs.min())), 0), min(int(np.ceil(xs.max())), W - 1)
            y0, y1 = max(int(np.floor(ys.min())), 0), min(int(np.ceil(ys.max())), H - 1)
            if x0 > x1 or y0 > y1:
                continue
            gx, gy = np.meshgrid(np.arange(x0, x1 + 1) + 0.5, np.arange(y0, y1 + 1) + 0.5)
            d = (ys[1] - ys[2]) * (xs[0] - xs[2]) + (xs[2] - xs[1]) * (ys[0] - ys[2])
            if abs(d) < 1e-9:
                continue
            w0 = ((ys[1] - ys[2]) * (gx - xs[2]) + (xs[2] - xs[1]) * (gy - ys[2])) / d
            w1 = ((ys[2] - ys[0]) * (gx - xs[2]) + (xs[0] - xs[2]) * (gy - ys[2])) / d
            w2 = 1 - w0 - w1
            inside = (w0 >= -1e-6) & (w1 >= -1e-6) & (w2 >= -1e-6)
            if not inside.any():
                continue
            # perspective-correct depth
            iz = w0 / zs[0] + w1 / zs[1] + w2 / zs[2]
            depth = 1 / np.where(iz > 0, iz, 1e-9)
            sub = zb[y0:y1 + 1, x0:x1 + 1]
            m = inside & (depth < sub)
            if not m.any():
                continue
            sub[m] = depth[m]
            ids[y0:y1 + 1, x0:x1 + 1][m] = k
            nrm[y0:y1 + 1, x0:x1 + 1][m] = n[t]
            c = np.clip(base * shade[t], 0, 1)
            if ghost:
                c = c * 0.35 + BG * 0.65
            col[y0:y1 + 1, x0:x1 + 1][m] = c
    if screen and glass_id is not None:
        paint_screen(col, ids == glass_id, nrm, eye, r, u, f, foc, W, H)
    # outlines: where the part changes, the depth jumps or the surface turns
    edge = np.zeros((H, W), bool)
    faint = np.zeros((H, W), bool)
    for dy, dx in ((0, 1), (1, 0), (1, 1)):
        a_id, b_id = ids[:H - dy, :W - dx], ids[dy:, dx:]
        a_z, b_z = zb[:H - dy, :W - dx], zb[dy:, dx:]
        a_n, b_n = nrm[:H - dy, :W - dx], nrm[dy:, dx:]
        diff = a_id != b_id
        both = (a_id >= 0) & (b_id >= 0)
        with np.errstate(invalid='ignore'):
            jump = both & (np.abs(a_z - b_z) > 0.004 * np.minimum(a_z, b_z) * (1 + 2 * (dx and dy)))
        turn = both & ~diff & ((a_n * b_n).sum(-1) < np.cos(np.radians(32)))
        e = diff | jump | turn
        # lines of ghosted parts are faint
        g = np.array(ghost_of + [True])
        weak = g[a_id] & g[b_id] & ~((a_id < 0) & ~g[b_id]) & ~((b_id < 0) & ~g[a_id])
        edge[:H - dy, :W - dx] |= e & ~weak
        faint[:H - dy, :W - dx] |= e & weak
    col[faint & ~edge] = col[faint & ~edge] * 0.55 + LINE * 0.45 * 0.6 + BG * 0.45 * 0.4
    col[edge] = LINE
    img = Image.fromarray((np.clip(col, 0, 1) * 255).astype(np.uint8))
    draw = ImageDraw.Draw(img)
    for a, b in arrows:
        pa, pb = project(a, eye, r, u, f, foc, W, H), project(b, eye, r, u, f, foc, W, H)
        arrow(draw, pa, pb, 7 * SS)
    img = img.resize(SIZE, Image.LANCZOS)
    return crop(img)


def project(p, eye, r, u, f, foc, W, H):
    rel = np.asarray(p, float) - eye
    return (W / 2 + foc * (rel @ r) / (rel @ f), H / 2 - foc * (rel @ u) / (rel @ f))


def arrow(draw, a, b, w):
    a, b = np.array(a), np.array(b)
    d = b - a
    L = np.linalg.norm(d)
    if L < 1:
        return
    d /= L
    nrm = np.array([-d[1], d[0]])
    head = min(L * 0.45, w * 4.2)
    neck = b - d * head
    draw.line([tuple(a), tuple(neck + d * 2)], fill=ARROW, width=int(w))
    draw.ellipse([a[0] - w / 2, a[1] - w / 2, a[0] + w / 2, a[1] + w / 2], fill=ARROW)
    draw.polygon([tuple(b), tuple(neck + nrm * head * 0.62), tuple(neck - nrm * head * 0.62)], fill=ARROW)


def crop(img):
    """Trim to the drawing, with a margin, centred on a canvas of SIZE."""
    a = np.asarray(img).astype(int)
    ink = np.abs(a - (BG * 255).astype(int)).sum(-1) > 12
    ys, xs = np.nonzero(ink)
    if len(xs) == 0:
        return img
    box = img.crop((xs.min(), ys.min(), xs.max() + 1, ys.max() + 1))
    m = 0.08
    k = min(SIZE[0] * (1 - 2 * m) / box.width, SIZE[1] * (1 - 2 * m) / box.height)
    box = box.resize((max(1, int(box.width * k)), max(1, int(box.height * k))), Image.LANCZOS)
    out = Image.new('RGB', SIZE, tuple((BG * 255).astype(int)))
    out.paste(box, ((SIZE[0] - box.width) // 2, (SIZE[1] - box.height) // 2))
    return out


def paint_screen(col, mask, nrm, eye, r, u, f, foc, W, H):
    """The box screen on the display's glass, where it faces the front."""
    if not os.path.exists(SCREEN):
        return
    tex = np.asarray(Image.open(SCREEN).convert('RGB')).astype(float) / 255
    th, tw = tex.shape[:2]
    mask = mask & (nrm[..., 1] < -0.9)
    ys, xs = np.nonzero(mask)
    dirs = f[None] + ((xs + 0.5 - W / 2) / foc)[:, None] * r[None] - ((ys + 0.5 - H / 2) / foc)[:, None] * u[None]
    t = (mc.BEZEL_T - eye[1]) / dirs[:, 1]
    hit = eye[None] + t[:, None] * dirs
    ax, az = mc.SCREEN_C[0], mc.Z0 + mc.SCREEN_C[1]     # the picture, in the middle of the bezel
    uu = (hit[:, 0] - (ax - mc.DISP_ACTIVE[0] / 2)) / mc.DISP_ACTIVE[0]
    vv = ((az + mc.DISP_ACTIVE[1] / 2) - hit[:, 2]) / mc.DISP_ACTIVE[1]
    ok = (uu >= 0) & (uu < 1) & (vv >= 0) & (vv < 1)
    c = np.zeros((len(xs), 3)) + 0.06
    c[ok] = tex[(vv[ok] * th).astype(int), (uu[ok] * tw).astype(int)]
    col[ys, xs] = c


def preview(palette, path):
    """Three views of the finished PC in a colour scheme, its screen on."""
    s = Scene(palette)
    case = ['body', 'screen_bezel', 'screen_holder', 'keyboard', 'key_panel', 'keys', 'keys_accent', 'button', 'lid', 'plunger_1',
            'plunger_2', 'stem', 'foot']
    out = Image.new('RGB', (2400, 600), 'white')
    for i, (az, el) in enumerate([(0, 6), (34, 16), (-58, 14)]):
        im = render(s, [(n, 0, False) for n in case] + [('display_glass', 0, False)], az, el, screen=True)
        out.paste(im.resize((800, 600), Image.LANCZOS), (800 * i, 0))
    out.save(path, optimize=True)
    print(os.path.relpath(path, HERE))


def main():
    if '--pdf' in sys.argv:
        # python3 make_manual.py --pdf: print both manual pages to PDF with Chrome
        return write_pdfs()
    if '--page' in sys.argv:
        # python3 make_manual.py --page: only rewrite manual/3in.html from index.html
        return write_3in_page()
    if '--preview' in sys.argv:
        # python3 make_manual.py --preview [game|palenight] [--screen 3.2]
        k = sys.argv.index('--preview')
        palette = sys.argv[k + 1] if len(sys.argv) > k + 1 else 'game'
        name = 'preview' + ('' if palette == 'game' else f'-{palette}') + ('' if mc.SCREEN_SIZE == '2' else '-3in')
        return preview(palette, os.path.join(HERE, name + '.png'))
    os.makedirs(OUT, exist_ok=True)
    s = Scene()
    P = s.parts
    case = ['body', 'screen_bezel', 'screen_holder', 'keyboard', 'key_panel', 'keys', 'keys_accent', 'button', 'lid', 'plunger_1',
            'plunger_2', 'stem', 'foot']
    inside = s.group('display') + s.group('speaker') + s.group('amp') + s.group('esp32')
    Z0, CX, SY = mc.Z0, mc.CX, mc.SY
    sc_z = Z0 + mc.SCREEN_C[1]
    slope_n = np.array([0, -np.sin(mc.SLOPE), np.cos(mc.SLOPE)])
    # the 3.2-inch version is the same PC 1.6 times bigger: the pictures move
    # its parts apart by as much more, and are saved as NAME-3in.png
    k = mc.SCALE
    sfx = '' if mc.SCREEN_SIZE == '2' else '-3in'
    up = lambda z: (0, 0, z * k)
    fwd = lambda y: (0, -y * k, 0)
    pics = {}

    # the finished PC, its screen on
    pics['finished'] = render(s, [(n, 0, False) for n in case] + [('display_glass', 0, False)], 32, 14, screen=True)

    # every printed part, apart
    keys_off = np.array(fwd(46)) + slope_n * 18 * k
    off = {'lid': up(46), 'plunger_1': up(78), 'plunger_2': up(78), 'keyboard': fwd(46),
           'key_panel': np.array(fwd(46)) + slope_n * 9 * k, 'keys': keys_off,
           'keys_accent': keys_off, 'button': keys_off, 'screen_bezel': fwd(34), 'screen_holder': np.array((64, 30, -6)) * k,
           'stem': up(-26), 'foot': up(-50)}
    pics['parts'] = render(s, [(n, off.get(n, 0), False) for n in case], 34, 16)

    # 1. the stand
    body_up, stem_up = 44 * k, 18 * k
    pics['stand'] = render(s, [('foot', 0, False), ('stem', (0, 0, stem_up), False), ('body', (0, 0, body_up), False)], 30, 14,
                           arrows=[((CX + 30 * k, SY, mc.FOOT[1] + mc.STEM[2] + stem_up + 2 * k), (CX + 30 * k, SY, mc.FOOT[1] + mc.STEM[2] + 4 * k)),
                                   ((CX + 46 * k, SY, Z0 + body_up + 14 * k), (CX + 46 * k, SY, Z0 + 16 * k))])

    # 2. the bezel, from the front
    pics['bezel'] = render(s, [('body', 0, True), ('foot', 0, True), ('stem', 0, True), ('screen_bezel', fwd(40), False)], 28, 12,
                           arrows=[((mc.W + 8 * k, -44 * k, sc_z), (mc.W + 8 * k, -8 * k, sc_z))])

    # 3. the display and its holder bars, from inside
    disp = s.group('display')
    if sfx:
        # the board's ridge would hide this display: only the front wall, from behind
        s.parts['body_front'] = s.parts['body'] ^ mc.box(-1, -1, Z0 - 1, mc.W + 1, mc.FRONT + 0.5, Z0 + mc.H + 1)
        s.colours['body_front'] = s.colours['body']
        pics['display'] = render(s, [('body_front', 0, True), ('screen_bezel', 0, True)]
                                 + [(n, (0, 34 * k, 0), False) for n in disp] + [('screen_holder', (0, 62 * k, 0), False)], 150, 20,
                                 arrows=[((CX + 20 * k, 80 * k, sc_z), (CX + 20 * k, 44 * k, sc_z))])
    else:
        pics['display'] = render(s, [('body_cut', 0, True), ('screen_bezel', 0, True)]
                                 + [(n, (0, 34, 0), False) for n in disp] + [('screen_holder', (0, 62, 0), False)], 128, 26,
                                 arrows=[((CX - 34, 80, sc_z), (CX - 34, 44, sc_z))])

    # 4. the keyboard
    pics['keyboard'] = render(s, [('body', 0, True), ('screen_bezel', 0, True), ('stem', 0, True), ('foot', 0, True),
                                  ('keyboard', fwd(34), False), ('key_panel', np.array(fwd(34)) + slope_n * 7 * k, False),
                                  ('keys', keys_off - (0, 12 * k, 0), False),
                                  ('keys_accent', keys_off - (0, 12 * k, 0), False), ('button', keys_off - (0, 12 * k, 0), False)], 34, 22,
                              arrows=[((mc.W + 10 * k, -72 * k, mc.deck_z0 + 8 * k), (mc.W + 10 * k, -40 * k, mc.deck_z0 + 8 * k)),
                                      (tuple(np.array((CX, -mc.DECK_D / 2, mc.deck_zb)) + keys_off - (0, 12 * k, 0) + slope_n * 10 * k),
                                       tuple(np.array((CX, -mc.DECK_D / 2 - 34 * k, mc.deck_zb)) + slope_n * 6 * k))])

    # 4, first: the switches into their pockets, the loose buttons over them, the panel off
    lift = lambda mm: slope_n * mm
    sw_items = [('keyboard', 0, False)] + [(n, lift(13), False) for n in ('power_switch', 'power_plunger', 'box_switch', 'box_plunger')] \
        + [(n, lift(13 + 14 * k), False) for n in ('keys', 'button')]
    sw_arrows = [(tuple(mc.slope_point(u, v, 5.0)), tuple(mc.slope_point(u, v, -4.0))) for u, v, _ in mc.switches()]
    pics['switches'] = render(s, sw_items, 24, 34, arrows=sw_arrows)

    # 5. the speaker and the amplifier (they don't grow, nor do their offsets)
    spk, amp = s.group('speaker'), s.group('amp')
    sy, sz = mc.SPK_C
    pics['sound'] = render(s, [('body_section', 0, True)] + [(n, (-34, 0, 0), False) for n in spk]
                           + [(n, (0, 0, 12), False) for n in amp], 62, 40,
                           arrows=[((mc.W - 52, sy, sz + 22), (mc.W - 12, sy, sz + 22)),
                                   ((mc.WALL + 10, mc.board_y0 + 2, Z0 + 30), (mc.WALL + 10, mc.board_y0 + 2, Z0 + 8))])

    # 7. the board
    esp = s.group('esp32')
    pics['board'] = render(s, [('body_cut', 0, True)] + [(n, 0, True) for n in disp + spk + amp]
                           + [(n, (0, 0, 46), False) for n in esp], 140, 34,
                           arrows=[((CX - 30, mc.board_y0 + 20, Z0 + mc.pcb_top + 54), (CX - 30, mc.board_y0 + 20, Z0 + mc.pcb_top + 14))])

    # everything inside, in place (for the wiring)
    pics['inside'] = render(s, [('body_section', 0, True), ('screen_bezel', 0, True)] + [(n, 0, False) for n in inside], 58, 30)

    # 8. the lid and the plunger caps
    lid_up = 40 * k
    pics['lid'] = render(s, [(n, 0, True) for n in case if n not in ('lid', 'plunger_1', 'plunger_2')]
                         + [('lid', (0, 0, lid_up), False), ('plunger_1', (0, 0, lid_up + 34), False), ('plunger_2', (0, 0, lid_up + 34), False)],
                         150, 30,
                         arrows=[((-14 * k, mc.D / 2, Z0 + mc.H + lid_up + 6), (-14 * k, mc.D / 2, Z0 + mc.H + 8))])

    for name, img in pics.items():
        img.save(os.path.join(OUT, f'{name}{sfx}.png'), optimize=True)
        print(f'manual/{name}{sfx}.png')
    if sfx:
        write_3in_page()


def write_3in_page():
    """manual/3in.html: the manual for the 3.2-inch version, made from
    index.html (the steps are the same; the pictures, the display, its wiring,
    the sizes and the flashing differ)."""
    s = open(os.path.join(OUT, 'index.html'), encoding='utf-8').read()

    def rep(a, b, count=1):
        nonlocal s
        assert s.count(a) == count, a[:60]
        s = s.replace(a, b)

    rep('<title>Pokémon Center PC build</title>', '<title>Pokémon Center PC build: 3.2-inch</title>')
    rep('with a working 2-inch screen', 'with a working 3.2-inch screen')
    rep('<h1>Build the Pokémon Center PC</h1>', '<h1>Build the bigger Pokémon Center PC</h1>')
    rep('it plays the game\'s PC sound when it turns on.', 'it plays the game\'s PC sound when it turns on. '
        'This is the bigger version, around a 3.2-inch screen (<a href="index.html">the 2-inch guide</a>).')
    rep('<b>66 × 122 × 144 mm</b>', '<b>106 × 195 × 229 mm</b>')
    for name in ('finished', 'parts', 'stand', 'bezel', 'display', 'switches', 'keyboard', 'sound', 'board', 'inside', 'lid', 'palenight'):
        s = s.replace(f"'{name}.png'", f"'{name}-3in.png'").replace(f'"{name}.png"', f'"{name}-3in.png"')
    # the link to this page, in its place a link back
    a = s.index('<section class="band" id="big"')
    b = s.index('</section>', a) + len('</section>')
    s = s[:a] + s[b:]
    rep('<a href="#big">3-inch</a>', '<a href="index.html">2-inch</a>')
    # printing
    rep('Print everything from <code>esp32/case/stl/print/</code>: each part is laid flat,',
        'Print everything from <code>esp32/case/stl-3in/print/</code> (made by <code>python3 esp32/case/make_case.py --screen 3.2</code>). '
        'It needs a 256 mm print bed: the foot is 173 mm long and the body 174 mm tall. Each part is laid flat,')
    rep('<code>stl/multicolor/</code>', '<code>stl-3in/multicolor/</code>')
    # what to buy
    rep("""  ['2-inch LCD', 'Waveshare "2inch LCD Module": ST7789, 320 × 240 IPS, a 58 × 35 mm board, with its 8-wire cable'],""",
        """  ['3.2-inch LCD', 'LCD wiki\\'s "3.2inch SPI Module ILI9341", MSP3217 (or MSP3218, the same with an unused touch panel): 320 × 240, an 89.30 × 55.04 mm board with a 14-pin header'],""")
    rep("""  ['Jumper wires', '5 female-to-female, 10 to 15 cm, for the amplifier'],""",
        """  ['Jumper wires', '13 female-to-female, 15 to 20 cm: 8 for the display, 5 for the amplifier'],""")
    # step 3
    rep("""'Seen from inside through a cut in the side wall: the display goes into its pocket behind the bezel, then two holder bars go in behind it.',""",
        """'The front wall seen from behind: the display goes into its pocket behind the bezel, its pins on the right seen from the front, then four holder pads go in behind its corners.',""")
    rep("""<li>Plug the display's 8-wire cable into its socket first. It's easier now than later.</li>""",
        """<li>Push eight jumper wires onto the display's pins first, VCC to LED (pins 1 to 8). It's easier now than later. Leave SDO(MISO) and the five T_ pins free.</li>""")
    rep("""Its socket goes on the right, seen from the front.</li>""", """Its pins go on the right, seen from the front.</li>""")
    rep("""<li>Press the two holder bars in behind it, one along the top edge and one along the bottom. A dot of glue keeps each in place.</li>""",
        """<li>Press the four holder pads in behind its corners, two along the top edge and two along the bottom. They leave room for the SD card socket on the display's back. A dot of glue keeps each in place.</li>""")
    rep("""change <code>MADCTL</code> in <code>esp32/device/src/lcd.rs</code> to <code>0xB0</code>.""",
        """change the ILI9341's <code>MADCTL</code> in <code>esp32/device/src/lcd.rs</code> to <code>0xE8</code>.""")
    # step 4: where to drill a body printed before the grey buttons worked
    rep('12.5 and 24 mm from the body\'s left side and 18.9 mm above its bottom', '20 and 38.4 mm from the body\'s left side and 35.4 mm above its bottom')
    # wiring: the 3.2-inch display's names
    rep("""const disp = [['VCC','J1',0,'#e5484d'],['GND','J1',21,'#30364a'],['DIN','J1',16,'#30a46c'],['CLK','J1',17,'#f5a524'],['CS','J1',15,'#e8c547'],['DC','J1',14,'#3b82f6'],['RST','J1',19,'#a0673a'],['BL','J1',18,'#8b93a7']];""",
        """const disp = [['VCC','J1',0,'#e5484d'],['GND','J1',21,'#30364a'],['SDI(MOSI)','J1',16,'#30a46c'],['SCK','J1',17,'#f5a524'],['CS','J1',15,'#e8c547'],['DC','J1',14,'#3b82f6'],['RESET','J1',19,'#a0673a'],['LED','J1',18,'#8b93a7']];""")
    rep("""s += device(20, 210, '2-inch display', '#2a5fb0', disp, -1);""", """s += device(20, 210, '3.2-inch display', '#2a5fb0', disp, -1);""")
    rep("""The display's cable and most jumper wires end in sockets that push straight onto the pins.""",
        """The jumper wires end in sockets that push straight onto the pins, the display's and the board's.""")
    # flashing
    rep("""cd esp32/device &amp;&amp; cargo run --release</code></pre>""", """cd esp32/device &amp;&amp; cargo run --release --features screen-3in</code></pre>""")
    rep('<a href="build-guide.pdf">PDF</a>', '<a href="build-guide-3in.pdf">PDF</a>')
    open(os.path.join(OUT, '3in.html'), 'w', encoding='utf-8').write(s)
    print('manual/3in.html')


# a still frame for each animation in the PDF: warming up, the box, the line as it switches off
STILLS = {'boot.gif': 20, 'screen.gif': 0, 'turn.gif': 17, 'off.gif': 25}


def write_pdfs():
    """manual/build-guide.pdf and build-guide-3in.pdf: the two manual pages
    printed by headless Chrome (CHROME=path to use another one), with every
    picture loaded and each animation as one still frame."""
    import base64
    import io
    import shutil
    import subprocess
    import tempfile
    chrome = os.environ.get('CHROME', '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome')
    stills = {}
    for name, n in STILLS.items():
        im = Image.open(os.path.join(OUT, name))
        im.seek(n)
        buf = io.BytesIO()
        im.convert('RGB').save(buf, 'PNG')
        stills[name] = 'data:image/png;base64,' + base64.b64encode(buf.getvalue()).decode()
    profile = tempfile.mkdtemp()
    try:
        for page, pdf in (('index.html', 'build-guide.pdf'), ('3in.html', 'build-guide-3in.pdf')):
            s = open(os.path.join(OUT, page), encoding='utf-8').read().replace(' loading="lazy"', '')
            for name, uri in stills.items():
                s = s.replace(f'src="{name}"', f'src="{uri}"')
            tmp = os.path.join(OUT, '.print-' + page)    # next to the pictures, so their paths work
            open(tmp, 'w', encoding='utf-8').write(s)
            try:
                subprocess.run([chrome, '--headless', '--disable-gpu', '--no-pdf-header-footer',
                                f'--user-data-dir={profile}', '--virtual-time-budget=20000',
                                f'--print-to-pdf={os.path.join(OUT, pdf)}', 'file://' + tmp],
                               check=True, capture_output=True)
            finally:
                os.remove(tmp)
            print('manual/' + pdf)
    finally:
        shutil.rmtree(profile, ignore_errors=True)


if __name__ == '__main__':
    main()
