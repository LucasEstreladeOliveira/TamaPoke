#!/usr/bin/env python3
"""A case for TamaPoke Link's ESP32-S3 shaped like the Pokémon Center PC in
Black 2 / White 2: a white cabinet with a teal screen, a slanted keyboard below
it like an old terminal's with the game PC's keys on it: two grey buttons that
turn to the box on the left or on the right, a big round purple power button,
and three cyan keys that are only for looks; a blue-grey top, on a dark stem and foot. A small speaker behind the grille in
the right side plays the game's PC sound when the link boots.

The screen is a real one: a 2-inch 320x240 IPS SPI display (Waveshare
"2inch LCD Module", 58 x 35 mm) sits in a pocket behind the navy bezel and
shows the boxes of your save. The board lies on a ridge near the top, its
pin rows free on both sides for the display's wires, USB ports through the
back wall; two capped plungers through the lid press its BOOT and RST buttons. Measure your
board, display and speaker and set BOARD_*, BUTTONS, DISP_* and SPEAKER below,
then:

  python3 -m pip install manifold3d trimesh numpy      # once
  python3 esp32/case/make_case.py                      # writes esp32/case/stl/

stl/print/       each part laid flat for printing, inlays with glue clearance
stl/multicolor/  every part in place, sharing one origin: load the front ones
                 together with the body in Bambu Studio ("load as one object
                 with multiple parts") and give each part its colour (AMS)

  python3 esp32/case/make_case.py --hardware DIR       # also stand-ins for the
                                                       # board, display, amp and
                                                       # speaker (for make_manual.py)
"""
import os
import sys

import numpy as np
import trimesh
from manifold3d import CrossSection, JoinType, Manifold

HERE = os.path.dirname(os.path.abspath(__file__))

# ---- the board: Espressif's ESP32-S3-DevKitC-1-N16R8 (v1.1), from Espressif's
# dimension drawing (DXF_ESP32-S3-DevKitC-1_V1.1_20220429): its two USB ports
# on one short edge, the WROOM-1 module's antenna sticking out past the other ----
BOARD_L = 62.74         # mm, USB edge to far edge
BOARD_W = 25.40         # mm
ANTENNA_OUT = 6.4       # how far the module's antenna sticks out past the far edge
PIN_ROW_IN = 1.27       # the pin rows' centres, in from the long edges
PIN_FIRST = 1.4         # the first pin's centre, from the far (antenna) edge
USB_X = (6.0, -6.7)     # the UART and USB ports' centres (+ right, seen from the front of the case)
PCB = 1.6
PINS_BELOW = 8.5        # header pins soldered pointing down (0 if none)
PARTS_ABOVE = 3.5       # tallest part on top (the USB sockets, the module's shield)
BUTTON_H = 2.0          # how far the buttons stand above the board
# (distance from the USB edge, offset from the board's centre line; + is to the
# right seen from the front of the case, i.e. the left of the board seen from
# its USB end)
BUTTONS = [(13.9, 5.0), (13.9, -5.3)]   # BOOT, RST
USB_CUT = (30.0, 12.0)  # the opening for both USB plugs, wide x tall

# ---- the display (Waveshare 2inch LCD Module; measure yours) ----
DISP_PCB = (58.0, 35.0)          # board, wide x tall (landscape, as mounted)
DISP_STACK = 4.0                 # front of the glass to the back of its board
DISP_ACTIVE = (40.8, 30.6)       # the picture, wide x tall
DISP_ACTIVE_OFFSET = (0.0, 0.0)  # the picture's centre from the board's centre (x right, z up, seen from the front)
BEZEL_T = 1.6                    # the navy bezel in front of the glass

# ---- the sound (a MAX98357A I2S amplifier board and a small round speaker) ----
SPEAKER = (28.0, 5.5)            # diameter, depth (with its magnet)
AMP = (17.8, 19.3)               # the amplifier board, for the manual's pictures

# ---- the cabinet (proportions taken from the game's sprite) ----
W, D, H = 66.0, 90.0, 109.0     # body width, depth, height
WALL, FRONT, FLOOR = 2.4, 7.6, 2.4   # the front wall holds the display
R = 3.0                          # corner radius of the vertical edges
LID_T = 5.0
FOOT = (44.5, 6.0, 6.0)          # width, height, corner radius (its depth follows the stem, below)
STEM = (26.7, 26.0, 22.0, 2.0)    # width, depth, height, corner radius
PEG = (14.0, 6.0)                # stem-to-body peg: side, length
FIT = 0.15                       # clearance of glue-in parts (print/ set)

# front layout, from the sprite (heights from the body's bottom)
SIDE = 4.5                                   # white margin left and right
SCREEN_Z = (52.4, 99.4)
BEZEL = 3.5

# the keyboard: a navy deck standing out of the front below the screen, its
# top sloping down to the front like a terminal's, with the game PC's keys on it
DECK_D = 32.0                    # how far it stands out
DECK_Z = 10.0                    # its bottom, above the body's bottom
DECK_FRONT = 9.0                 # the height of its front edge
DECK_SLOPE = 20.0                # degrees
# The keys, as on the game's PC: two grey buttons at the back left, three cyan
# keys slanting across the front left, a big round purple button at the front
# right. (u across from the body's left side, v up the slope from the
# keyboard's front edge, mm; the cyan ones sit 1 mm deep in sockets in the panel.)
GREY_KEYS = [(12.5, 25.0), (24.0, 25.0)]     # centres
GREY_SIZE = (8.0, 4.5)
CYAN_KEYS = [(12.5, 12.5), (21.0, 12.5), (29.5, 12.5)]
CYAN_SIZE = (3.4, 11.0)
CYAN_TILT = -35.0                            # degrees, leaning right like the sprite's (their ends are round)
ROUND_KEY = (48.5, 15.0, 8.5)                # centre u, v and radius
KEY_UP = 1.6                                 # how far the keys stand above the deck
ROUND_UP = 3.6                               # the round button's dome
SOCKET = 1.0
# The round button is the power button: a loose cap whose flange is held
# under the panel, pressing a silent 8 x 8 x 5 mm switch with a silicone dome
# (4 pins; sold as G77 or KLT-112) in a pocket in the keyboard. Its wires run
# back through a channel into the body. Measure your switch: if it's taller
# than 5.2 mm the cap would hold it down, so set its height here.
FLANGE = (1.4, 1.2)                          # how far the cap's flange sticks out, its thickness
CAP_PLAY = 0.3                               # the gap round the cap in the panel's hole
SWITCH = (8.0, 3.0, 5.0, 1.75)               # the switch: width, body height, height with its dome, the dome's tip's radius
SWITCH_LEGS = (9.4, 4.5)                     # across its legs, and between the two on one side
SWITCH_GAP = 0.2                             # between the dome and the cap at rest
# A silicone dome goes down 1 to 2 mm, where a clicky switch goes 0.25: that
# much room under the flange, and more for a press on the cap's edge, which tips it.
KEY_ROOM = 2.6
WIRE_R = 1.6                                 # the wire channel's radius
WIRE_OUT = (-5.9, -9.2)                      # how deep under the keys the wires' holes in the body are: the power button's, the grey ones'
# The two grey buttons turn the boxes on the screen, left and right. They work
# like the round one, each over a switch of its own. Beside every switch is room
# for its legs, and under it for the wires; a groove between the two grey
# ones' pockets takes the wire that joins their grounds.
GREY_FLANGE = 1.0                            # how far their flange sticks out
GREY_EXTRA = 1.0                             # they stand this much higher than the cyan ones, to stay above the panel when pressed
LEG_ROOM = (0.9, 2.6)                        # beside the switch on its two leg sides; under it
# the navy panel the keys stand on, set into the keyboard's top with the
# body's white border around it, as around the screen
PANEL_T = 1.6                                # its thickness (and the recess's depth)
PANEL_BORDER = (SIDE, 4.0, 4.0)              # white left and right, at the front edge, at the back

DISP_GLASS = None                            # the glass, wide x tall (None: just round the picture)
DISP_HOLDER_PADS = None                      # the holder bars only this long at each end (clear of parts on the back)
SCALE = 1.0


def screen_choice():
    """Which display the case is for: --screen 3.2 (or PC_SCREEN=3.2) for the
    3.2-inch one, otherwise the 2-inch."""
    a = sys.argv
    if '--screen' in a:
        return a[a.index('--screen') + 1]
    return os.environ.get('PC_SCREEN', '2')


SCREEN_SIZE = screen_choice()
if SCREEN_SIZE in ('3', '3.2'):
    SCREEN_SIZE = '3.2'
    # ---- the 3.2-inch version: LCD wiki's MSP3217 / MSP3218 (ILI9341, 320 x
    # 240), from its outline drawing (LCM OUTLINE MSP3217 V1.0, 2024-04-16).
    # Mounted landscape with its pin header on the right (seen from the front).
    DISP_PCB = (89.30, 55.04)
    DISP_STACK = 4.5                         # "total thickness excluding header"
    DISP_ACTIVE = (64.80, 48.60)
    # the picture sits 9.30 mm from the PCB's far end and 15.20 from the header's
    DISP_ACTIVE_OFFSET = (-(15.20 - 9.30) / 2, 0.0)
    DISP_GLASS = (77.70, 55.04)              # the backlight's outline, centred on the board
    DISP_HOLDER_PADS = 20.0                  # its SD socket is on the back, mid-way along an edge
    # the whole PC grows with the screen; the bought parts and the walls,
    # clearances and the power switch stay as they are
    SCALE = 1.6
    k = SCALE
    W, D, H, R, LID_T = W * k, D * k, H * k, R * k, LID_T * k
    FOOT = tuple(v * k for v in FOOT)
    STEM = tuple(v * k for v in STEM)
    PEG = tuple(v * k for v in PEG)
    SIDE, BEZEL = SIDE * k, BEZEL * k
    SCREEN_Z = tuple(v * k for v in SCREEN_Z)
    DECK_D, DECK_Z, DECK_FRONT = DECK_D * k, DECK_Z * k, DECK_FRONT * k
    GREY_KEYS = [(u * k, v * k) for u, v in GREY_KEYS]
    GREY_SIZE = tuple(v * k for v in GREY_SIZE)
    CYAN_KEYS = [(u * k, v * k) for u, v in CYAN_KEYS]
    CYAN_SIZE = tuple(v * k for v in CYAN_SIZE)
    ROUND_KEY = tuple(v * k for v in ROUND_KEY)
    KEY_UP, ROUND_UP = KEY_UP * k, ROUND_UP * k
    PANEL_BORDER = tuple(v * k for v in PANEL_BORDER)
elif SCREEN_SIZE != '2':
    sys.exit(f'--screen {SCREEN_SIZE}: the case is for a 2-inch or a 3.2-inch display')
STL_DIR = os.path.join(HERE, 'stl' if SCREEN_SIZE == '2' else 'stl-3in')

Z0 = FOOT[1] + STEM[2]                       # the body's bottom in the assembly
CX, CY = W / 2, D / 2
# As in the sprite the stem stands near the front, so it shows below the screen
# and the foot sticks out in front; the foot runs far back so a USB cable
# pulling at the back can't tip the case over.
SY = 6.0 * SCALE + STEM[1] / 2
FOOT_Y = (-DECK_D + 4.0 * SCALE, D - 10.0 * SCALE)       # out in front under the keyboard too
SEG = 48


def rrect(x0, y0, x1, y1, r):
    """A rounded rectangle in the XY plane."""
    r = max(0.01, min(r, (x1 - x0) / 2 - 0.01, (y1 - y0) / 2 - 0.01))
    return CrossSection.square([x1 - x0 - 2 * r, y1 - y0 - 2 * r]).translate([x0 + r, y0 + r]) \
        .offset(r, JoinType.Round, quality=SEG)


def box(x0, y0, z0, x1, y1, z1, r=0.0):
    """A box with its vertical edges rounded by r."""
    if r <= 0:
        return Manifold.cube([x1 - x0, y1 - y0, z1 - z0]).translate([x0, y0, z0])
    return rrect(x0, y0, x1, y1, r).extrude(z1 - z0).translate([0, 0, z0])


def front(x0, x1, z0, z1, r, y0, y1):
    """A plate on the front: a rounded rectangle in X-Z, from y0 to y1 deep."""
    cs = rrect(x0, z0, x1, z1, r)
    return cs.extrude(y1 - y0).rotate([90, 0, 0]).translate([0, y1, 0])


def front_shape(cs, y0, y1):
    return cs.extrude(y1 - y0).rotate([90, 0, 0]).translate([0, y1, 0])


def side_shape(cs, x0, x1):
    """A shape in Y-Z (y across, z up) pushed through from x0 to x1."""
    return cs.extrude(x1 - x0).rotate([90, 0, 90]).translate([x0, 0, 0])


def cyl_y(x, z, r, y0, y1):
    return Manifold.cylinder(y1 - y0, r, quality=SEG).rotate([-90, 0, 0]).translate([x, y0, z])


# ---------------------------------------------------------------- geometry
pcb_top = H - 10.0 - PARTS_ABOVE                     # leaves 10 mm under the lid
shelf = pcb_top - PCB                                # the ridge's top: the board lies on it
board_y1 = D - WALL - 0.5                            # the USB edge
board_y0 = board_y1 - BOARD_L
button_top = Z0 + pcb_top + BUTTON_H
usb_z = Z0 + pcb_top + 1.6
assert board_y0 - ANTENNA_OUT > FRONT + 6, 'the board is too long for the case: make D bigger'
assert BOARD_W + 4 < W - 2 * WALL, 'the board is too wide for the case'
assert DISP_PCB[0] + 0.4 < W - 2 * WALL, 'the display is too wide for the case'
assert BEZEL_T + DISP_STACK + 1.2 < FRONT, 'the front wall is too thin for the display'
SCREEN_C = (W / 2, (SCREEN_Z[0] + SCREEN_Z[1]) / 2)  # the screen's centre on the front (x, z from the body's bottom)
# the display's board sits off-centre so that its picture is in the middle of the bezel
DISP_C = (SCREEN_C[0] - DISP_ACTIVE_OFFSET[0], SCREEN_C[1] - DISP_ACTIVE_OFFSET[1])
assert DISP_C[0] + DISP_PCB[0] / 2 + 0.2 < W - WALL - 0.8 and DISP_C[0] - DISP_PCB[0] / 2 - 0.2 > WALL + 0.8, \
    'the display runs into a side wall'

px0, px1 = SIDE, W - SIDE                            # the screen's sides

SLOPE = np.radians(DECK_SLOPE)
deck_z0 = Z0 + DECK_Z
deck_zf = deck_z0 + DECK_FRONT                                  # top of the front edge
deck_zb = deck_zf + DECK_D * np.tan(SLOPE)                      # top at the back
deck_x = (0.0, W)                                               # as wide as the body
SLOPE_L = DECK_D / np.cos(SLOPE)                                # the top's length along the slope
assert deck_zb + 6 < Z0 + SCREEN_Z[0], 'the keyboard runs into the screen'
panel_uv = (PANEL_BORDER[0], PANEL_BORDER[1], W - PANEL_BORDER[0], SLOPE_L - PANEL_BORDER[2])   # u0, v0, u1, v1
assert ROUND_KEY[0] + ROUND_KEY[2] < panel_uv[2] - 2 and ROUND_KEY[1] + ROUND_KEY[2] < panel_uv[3] - 2, \
    'the round button is off the panel'
flange_w = -PANEL_T - FLANGE[1]                                 # the flange's underside (w, out of the deck)
switch_w = flange_w - SWITCH_GAP - SWITCH[2]                                 # the switch pocket's floor
SPK_C = (40.0 * SCALE, Z0 + 32.0 * SCALE)                                       # the speaker's centre on the right wall: y, z
SPK_R = SPEAKER[0] / 2 + 0.25


def on_slope(m):
    """A shape made flat (x across, y up the slope from the deck's front top
    edge, z out of the deck) put onto the keyboard's top."""
    return m.rotate([DECK_SLOPE, 0, 0]).translate([0, -DECK_D, deck_zf])


def key_shapes(kind, grow=0.0):
    """The outlines of one kind of key ('grey', 'cyan' or 'round'), flat, grown by `grow`."""
    out = []
    if kind == 'grey':
        for (u, v) in GREY_KEYS:
            out.append(rrect(u - GREY_SIZE[0] / 2 - grow, v - GREY_SIZE[1] / 2 - grow,
                             u + GREY_SIZE[0] / 2 + grow, v + GREY_SIZE[1] / 2 + grow, 1.0))
    elif kind == 'cyan':
        for (u, v) in CYAN_KEYS:
            a, b = CYAN_SIZE[0] / 2 + grow, CYAN_SIZE[1] / 2 + grow
            out.append(rrect(-a, -b, a, b, a).rotate(CYAN_TILT).translate([u, v]))   # round ends
    else:
        u, v, r = ROUND_KEY
        out.append(CrossSection.circle(r + grow, SEG).translate([u, v]))
    return out


def slope_point(u, v, w):
    """A point on the keyboard's top (u across, v up the slope, w out of it) in the assembly."""
    a = SLOPE
    return np.array([u, -DECK_D + v * np.cos(a) - w * np.sin(a), deck_zf + v * np.sin(a) + w * np.cos(a)])


def switches():
    """The three switches: (u, v, the height in its pocket where the wire
    channel starts). The power button's first, then the grey ones'."""
    return [(u, v, switch_w - LEG_ROOM[1] + WIRE_R) for u, v in [ROUND_KEY[:2]] + GREY_KEYS]


def wire_exit(switch):
    """Where a switch's wires leave the keyboard's tongue: x, z. It doesn't
    follow the switch's depth, so a body printed earlier still fits."""
    u, v, _ = switch
    z = slope_point(u, v, WIRE_OUT[0 if (u, v) == ROUND_KEY[:2] else 1])[2]
    return u, float(np.clip(z, deck_z0 + 2.0 + WIRE_R + 1.0, deck_zb - 3.0 - WIRE_R - 1.0))


def keys(kind, fit):
    """The keys of one kind, flat: a stub in its socket, the key standing above
    the deck with its top edge eased (the round one a low dome)."""
    out = None
    for cs in key_shapes(kind, -fit):
        k = cs.extrude(SOCKET + 0.01).translate([0, 0, -SOCKET])
        if kind == 'round':
            # the power button: a flange under the panel, through its hole, a low dome
            u, v, r = ROUND_KEY
            k = Manifold.cylinder(FLANGE[1], r + FLANGE[0], quality=SEG).translate([u, v, flange_w])
            k += Manifold.cylinder(PANEL_T + 0.8 + 0.01, r, quality=SEG).translate([u, v, -PANEL_T - 0.01])
            dome = Manifold.sphere(r, quality=SEG).scale([1, 1, (ROUND_UP - 0.8) / r]).translate([u, v, 0.79])
            k += dome ^ box(u - r - 1, v - r - 1, 0.79, u + r + 1, v + r + 1, ROUND_UP + 1)
        else:
            if kind == 'grey':
                # a loose cap: a flange under the panel, then up through its hole
                k = cs.offset(GREY_FLANGE, JoinType.Round, quality=SEG).extrude(FLANGE[1]).translate([0, 0, flange_w])
                k += cs.extrude(PANEL_T + 0.02).translate([0, 0, -PANEL_T - 0.01])
            b = cs.bounds()
            sx = 1 - 0.8 / max(b[2] - b[0], 1.0)
            sy = 1 - 0.8 / max(b[3] - b[1], 1.0)
            c = ((b[0] + b[2]) / 2, (b[1] + b[3]) / 2)
            top = cs.translate([-c[0], -c[1]]).extrude(KEY_UP + (GREY_EXTRA if kind == 'grey' else 0), scale_top=[sx, sy]).translate([c[0], c[1], 0])
            k += top
        out = k if out is None else out + k
    return out


def make(fit):
    """Every part in its place; `fit` shrinks the inlays for gluing."""
    p = {}
    # --- body: a rounded box, open at the top
    body = box(0, 0, Z0, W, D, Z0 + H, R)
    body -= box(WALL, FRONT, Z0 + FLOOR, W - WALL, D - WALL, Z0 + H + 1, max(R - WALL, 0.6))
    # a ridge for the board, from the floor, against the back wall: the board
    # lies on it and its pin rows (and the display's wires on them) hang free
    rw = BOARD_W / 2 - 3.6
    ridge = box(CX - rw, board_y0 - 1.6, Z0 + 1, CX + rw, D - WALL + 0.5, Z0 + shelf)
    void = box(CX - rw + 1.6, board_y0, Z0 + FLOOR, CX + rw - 1.6, D - WALL - 1.6, Z0 + shelf - 2.0)
    void -= box(CX - PEG[0] / 2 - 2.5, SY - PEG[0] / 2 - 2.5, Z0, CX + PEG[0] / 2 + 2.5, SY + PEG[0] / 2 + 2.5, Z0 + PEG[1] + 2.5)
    body += ridge - void
    # a front stop against the board's edge, lower than its top: the module's
    # antenna sticks out over it
    body += box(CX - rw, board_y0 - 1.6, Z0 + shelf - 0.01, CX + rw, board_y0 - 0.4, Z0 + pcb_top - 0.3)
    # four guides beside the board's corners keep it from sliding sideways
    gi = BOARD_W / 2 + 0.4
    for yy in (board_y0 + 2, board_y1 - 14):
        for sx in (-1, 1):
            x0 = CX + sx * gi if sx > 0 else CX - gi - 1.6
            post = box(x0, yy, Z0 + 1, x0 + 1.6, yy + 8, Z0 + pcb_top + 1.5)
            arm = box(min(x0, CX + sx * rw), yy, Z0 + 1, max(x0 + 1.6, CX + sx * rw), yy + 8, Z0 + 8)
            body += post + arm   # tied to the ridge at the bottom, clear of the pins above
    # front recesses: the screen and the key panel
    body -= front(px0, px1, Z0 + SCREEN_Z[0], Z0 + SCREEN_Z[1], 2.0, -1, BEZEL_T)
    dw, dh = DISP_PCB[0] / 2 + 0.2, DISP_PCB[1] / 2 + 0.2
    body -= front(DISP_C[0] - dw, DISP_C[0] + dw, Z0 + DISP_C[1] - dh, Z0 + DISP_C[1] + dh, 0.5, BEZEL_T - 0.01, FRONT + 1)
    # the keyboard's tongue goes into a slot
    body -= front(px0, px1, deck_z0 + 2.0, deck_zb - 3.0, 1.0, -1, 3.0)
    # and the buttons' wires go on through the wall
    for sw in switches():
        wx, wz = wire_exit(sw)
        body -= Manifold.cylinder(FRONT + 2, WIRE_R, quality=SEG).rotate([-90, 0, 0]).translate([wx, 2.0, wz])
    # the speaker: a grille through the right wall, and a ledge and two posts
    # inside that hold the speaker against it (a dot of glue keeps it there)
    sy, sz = SPK_C
    xi = W - WALL
    for k in range(-3, 4):
        dz = k * 3.4
        half = np.sqrt(max(0.0, 11.0 ** 2 - dz ** 2))
        if half > 3:
            body -= side_shape(rrect(sy - half, sz + dz - 0.8, sy + half, sz + dz + 0.8, 0.79), xi - 1, W + 1)
    deep = SPEAKER[1] + 0.5
    ledge = Manifold.hull(box(xi - deep, sy - 9, sz - SPK_R - 2, xi + 0.5, sy + 9, sz - SPK_R)
                          + box(xi - 0.01, sy - 9, sz - SPK_R - 2 - deep, xi + 0.5, sy + 9, sz - SPK_R))
    body += ledge
    for sgn in (-1, 1):
        y0 = sy + sgn * SPK_R if sgn > 0 else sy - SPK_R - 2.0
        post = Manifold.hull(box(xi - deep, y0, sz - SPK_R - 2, xi + 0.5, y0 + 2.0, sz + 8)
                             + box(xi - 0.01, y0, sz - SPK_R - 2 - deep, xi + 0.5, y0 + 2.0, sz + 8 + deep))
        body += post
    # back: the USB plugs, and air on both sides of the platform
    uw, uh = USB_CUT
    back = lambda x0, x1, z0, z1, r: rrect(x0, z0, x1, z1, r).extrude(WALL + 2).rotate([90, 0, 0]).translate([0, D + 1, 0])
    body -= back(CX - uw / 2, CX + uw / 2, usb_z - uh / 2, usb_z + uh / 2, 2.0)
    for i in range(5):
        z = Z0 + 18 + i * 7
        gx = BOARD_W / 2 + 2.0      # outside the guides
        for x0 in (WALL + 3.0, CX + gx + 2.5):
            x1 = min(x0 + 9.0, CX - gx - 2.5) if x0 < CX else W - WALL - 3.0
            body -= back(x0, x1, z, z + 2.6, 1.2)
    # the stem's socket
    s = PEG[0] / 2 + 0.25
    body -= box(CX - s, SY - s, Z0 - 1, CX + s, SY + s, Z0 + PEG[1] + 0.5)
    p['body'] = body

    # --- the screen: a navy bezel with a window onto the display's picture,
    # and two bars that hold the display in its pocket from behind
    so = rrect(px0 + fit, Z0 + SCREEN_Z[0] + fit, px1 - fit, Z0 + SCREEN_Z[1] - fit, 2.0)
    ax, az = SCREEN_C[0], Z0 + SCREEN_C[1]          # the picture, in the middle
    aw, ah = DISP_ACTIVE[0] / 2 + 0.6, DISP_ACTIVE[1] / 2 + 0.6
    si = rrect(ax - aw, az - ah, ax + aw, az + ah, 1.0)
    p['screen_bezel'] = front_shape(so - si, 0.0, BEZEL_T)
    hold_y0 = BEZEL_T + DISP_STACK + 0.2
    dw, dh = DISP_PCB[0] / 2 - 0.3 - fit, DISP_PCB[1] / 2 + 0.2   # clear of the pocket's rounded corners
    bars = None
    for sz in (-1, 1):
        z0 = Z0 + DISP_C[1] + (dh - 4.0 if sz > 0 else -dh)
        spans = [(-dw, dw)] if DISP_HOLDER_PADS is None else [(-dw, -dw + DISP_HOLDER_PADS), (dw - DISP_HOLDER_PADS, dw)]
        for a, b in spans:
            bar = box(DISP_C[0] + a, hold_y0, z0, DISP_C[0] + b, FRONT, z0 + 4.0)
            bars = bar if bars is None else bars + bar
    p['screen_holder'] = bars
    # --- the keyboard: a wedge in the body's colour, as wide as the body, its
    # front corners rounded like the body's; a tongue goes into the body's slot
    pts = [(x, y, z) for x in deck_x for (y, z) in
           ((-DECK_D, deck_z0), (-DECK_D, deck_zf), (0.0, deck_z0), (0.0, deck_zb))]
    deck = Manifold.hull_points(pts) ^ box(deck_x[0], -DECK_D, deck_z0 - 1, deck_x[1], 3 * R, deck_zb + 1, R)
    deck += front(px0 + fit, px1 - fit, deck_z0 + 2.0 + fit, deck_zb - 3.0 - fit, 1.0, -0.01, 3.0 - fit)
    # the navy panel sits in a recess in its top, the white border around it
    u0, v0, u1, v1 = panel_uv
    deck -= on_slope(rrect(u0, v0, u1, v1, 2.0).extrude(PANEL_T + 1).translate([0, 0, -PANEL_T]))
    panel = rrect(u0 + fit, v0 + fit, u1 - fit, v1 - fit, 2.0).extrude(PANEL_T).translate([0, 0, -PANEL_T])
    # the cyan keys sit in sockets in the panel; the buttons go through it
    for cs in key_shapes('cyan'):
        panel -= cs.extrude(SOCKET + 1).translate([0, 0, -SOCKET])
    for cs in key_shapes('grey', CAP_PLAY):
        panel -= cs.extrude(PANEL_T + 2).translate([0, 0, -PANEL_T - 1])
    u, v, r = ROUND_KEY
    panel -= Manifold.cylinder(PANEL_T + 2, r + CAP_PLAY, quality=SEG).translate([u, v, -PANEL_T - 1])
    # under the panel: room for the flanges to move, then each switch's pocket,
    # open to the top, with room for its legs left and right and wires under it
    deck -= on_slope(Manifold.cylinder(FLANGE[1] + KEY_ROOM + 0.01, r + FLANGE[0] + 0.4, quality=SEG)
                     .translate([u, v, flange_w - KEY_ROOM]))
    for cs in key_shapes('grey', GREY_FLANGE + 0.25):
        deck -= on_slope(cs.extrude(FLANGE[1] + KEY_ROOM + 0.01).translate([0, 0, flange_w - KEY_ROOM]))
    sw = SWITCH[0] / 2 + 0.25
    leg, under = LEG_ROOM
    lv = SWITCH_LEGS[1] / 2 + 1.1
    for u, v, _ in switches():
        deck -= on_slope(box(u - sw, v - sw, switch_w, u + sw, v + sw, -PANEL_T + 0.01))
        for sgn in (-1, 1):
            a, b = sorted((u + sgn * (sw - 0.6), u + sgn * (sw + leg)))
            deck -= on_slope(box(a, v - lv, switch_w - under, b, v + lv, -PANEL_T + 0.01))
        deck -= on_slope(box(u - sw, v - WIRE_R, switch_w - under, u + sw, v + WIRE_R, switch_w + 0.01))
    (ua, va), (ub, _) = GREY_KEYS
    deck -= on_slope(box(ua + sw, va - 0.9, switch_w - under, ub - sw, va + 0.9, -PANEL_T + 0.01))
    # the wires' channels, from each switch back through the tongue
    for su, sv, w in switches():
        wx, wz = wire_exit((su, sv, w))
        start = on_slope(Manifold.sphere(WIRE_R, quality=SEG).translate([su, sv, w]))
        deck -= Manifold.hull(start + Manifold.sphere(WIRE_R, quality=SEG).translate([wx, -6.0, wz])) \
            + Manifold.cylinder(10.0, WIRE_R, quality=SEG).rotate([-90, 0, 0]).translate([wx, -6.0, wz])
    p['keyboard'] = deck
    p['key_panel'] = on_slope(panel)
    p['keys'] = on_slope(keys('grey', fit))
    p['keys_accent'] = on_slope(keys('cyan', fit))
    p['button'] = on_slope(keys('round', fit))

    # --- the lid: a blue-grey top with a lip, and guides for the plungers
    top = Z0 + H
    lid = box(0, 0, top, W, D, top + LID_T - 1.0, R)
    lid += box(0.8, 0.8, top + LID_T - 1.01, W - 0.8, D - 0.8, top + LID_T, R - 0.8)
    c = 0.25
    lip = box(WALL + c, FRONT + c, top - 4, W - WALL - c, D - WALL - c, top + 0.01, max(R - WALL, 0.6))
    lip -= box(WALL + c + 1.6, FRONT + c + 1.6, top - 5, W - WALL - c - 1.6, D - WALL - c - 1.6, top + 1, 0.6)
    lid += lip
    tube_bottom = button_top + 3.0
    plungers = []
    for (u, v) in BUTTONS:
        bx, by = CX + v, board_y1 - u
        lid += Manifold.cylinder(top - tube_bottom + 0.01, 3.0, quality=SEG).translate([bx, by, tube_bottom])
        lid -= Manifold.cylinder(LID_T + top - tube_bottom + 2, 1.8, quality=SEG).translate([bx, by, tube_bottom - 1])
        # a round cap rests on the lid; the stem stops just above the button
        # (pressing the cap moves it down onto it)
        pl = Manifold.cylinder(top + LID_T - button_top - 0.5 + 0.01, 1.5, quality=SEG).translate([bx, by, button_top + 0.5])
        pl += Manifold.cylinder(1.6, 3.0, quality=SEG).translate([bx, by, top + LID_T])
        plungers.append(pl)
    p['lid'] = lid
    for i, pl in enumerate(plungers):
        p[f'plunger_{i + 1}'] = pl

    # --- the stand: a dark stem on a blue foot, with the peg into the body
    fw, fh, fr = FOOT
    fy0, fy1 = FOOT_Y
    foot = box(CX - fw / 2, fy0, 0, CX + fw / 2, fy1, fh - 1.2, fr)
    foot += box(CX - fw / 2 + 1.2, fy0 + 1.2, fh - 1.21, CX + fw / 2 - 1.2, fy1 - 1.2, fh, fr - 1.2)
    sw, sd, sh, sr = STEM
    # a 1 mm socket in the foot puts the stem in its place
    foot -= box(CX - sw / 2 - fit, SY - sd / 2 - fit, fh - 1.0, CX + sw / 2 + fit, SY + sd / 2 + fit, fh + 1, sr)
    p['foot'] = foot
    stem = box(CX - sw / 2, SY - sd / 2, fh - 1.0, CX + sw / 2, SY + sd / 2, fh + sh, sr)
    stem += box(CX - PEG[0] / 2, SY - PEG[0] / 2, fh + sh - 0.01, CX + PEG[0] / 2, SY + PEG[0] / 2, fh + sh + PEG[1], 1.0)
    p['stem'] = stem
    return p


def switch_shape():
    """A silent switch standing on z = 0: its body, its silicone dome, and its
    legs, trimmed to 2 mm."""
    a, (across, apart) = SWITCH[0] / 2 - 0.1, SWITCH_LEGS
    dome = Manifold.cylinder(1.0, 3.0, SWITCH[3], quality=SEG).translate([0, 0, SWITCH[1]]) \
        + Manifold.cylinder(SWITCH[2] - SWITCH[1], SWITCH[3], quality=SEG).translate([0, 0, SWITCH[1]])
    legs = [box(min(sx * a, sx * across / 2), sy * apart / 2 - 0.35, -2.0,
                max(sx * a, sx * across / 2), sy * apart / 2 + 0.35, 1.5) for sx in (-1, 1) for sy in (-1, 1)]
    return {'switch': box(-a, -a, 0, a, a, SWITCH[1]), 'plunger': dome, 'legs': sum(legs, Manifold())}


def hardware():
    """Stand-ins for the bought parts, in place (for the manual's pictures; not
    printed): the board, the display, the amplifier and the speaker."""
    h = {}
    # the ESP32-S3 board: a black board, the module's can, two USB sockets, the pins below
    z0, z1 = Z0 + shelf, Z0 + pcb_top
    h['esp32_pcb'] = box(CX - BOARD_W / 2, board_y0, z0, CX + BOARD_W / 2, board_y1, z1, 0.8)
    m0 = board_y0 - ANTENNA_OUT                                                     # the module, 18 x 25.5 mm
    h['esp32_module'] = box(CX - 9.0, m0 + 6.4, z1, CX + 9.0, m0 + 25.5, z1 + 3.1, 0.3) \
        + box(CX - 9.0, m0, z1, CX + 9.0, m0 + 6.41, z1 + 0.8)                      # its antenna end
    h['esp32_usb'] = None
    for ux in USB_X:
        u = box(CX + ux - 4.1, board_y1 - 6.8, z1, CX + ux + 4.1, board_y1 + 0.7, z1 + 3.2, 1.2)
        h['esp32_usb'] = u if h['esp32_usb'] is None else h['esp32_usb'] + u
    btn = None
    for (u, v) in BUTTONS:
        b = box(CX + v - 1.6, board_y1 - u - 1.6, z1, CX + v + 1.6, board_y1 - u + 1.6, z1 + BUTTON_H, 0.4)
        btn = b if btn is None else btn + b
    h['esp32_buttons'] = btn
    pins = strips = None
    for sx in (-1, 1):
        x = CX + sx * (BOARD_W / 2 - PIN_ROW_IN)
        y0 = board_y0 + PIN_FIRST - 1.27
        y1 = y0 + 22 * 2.54
        st = box(x - 1.25, y0, z0 - 2.5, x + 1.25, y1, z0)
        pn = box(x - 0.32, y0 + 0.9, z0 - PINS_BELOW, x + 0.32, y1 - 0.9, z0 - 2.5)
        strips = st if strips is None else strips + st
        pins = pn if pins is None else pins + pn
    h['esp32_header'] = strips
    h['esp32_pins'] = pins
    # the display: its glass in front, its board behind, the cable's socket on the back
    cx, cz = DISP_C[0], Z0 + DISP_C[1]
    yb = BEZEL_T + DISP_STACK
    h['display_pcb'] = box(cx - DISP_PCB[0] / 2, yb - 1.6, cz - DISP_PCB[1] / 2, cx + DISP_PCB[0] / 2, yb, cz + DISP_PCB[1] / 2)
    gx, gz = cx + DISP_ACTIVE_OFFSET[0], cz + DISP_ACTIVE_OFFSET[1]
    if DISP_GLASS is None:
        h['display_glass'] = box(gx - DISP_ACTIVE[0] / 2 - 2.6, BEZEL_T, gz - DISP_ACTIVE[1] / 2 - 1.6,
                                 gx + DISP_ACTIVE[0] / 2 + 2.6, yb - 1.6, gz + DISP_ACTIVE[1] / 2 + 1.6)
    else:
        h['display_glass'] = box(cx - DISP_GLASS[0] / 2, BEZEL_T, cz - DISP_GLASS[1] / 2 + 0.2,
                                 cx + DISP_GLASS[0] / 2, yb - 1.6, cz + DISP_GLASS[1] / 2 - 0.2)
    if SCREEN_SIZE == '2':
        h['display_socket'] = box(cx + DISP_PCB[0] / 2 - 9.0, yb, cz - 5.0, cx + DISP_PCB[0] / 2 - 4.0, yb + 4.5, cz + 5.0)
    else:
        # its 14-pin header along the right end, pointing back, and the SD
        # socket on the back, mid-way along the bottom edge
        hx = cx + DISP_PCB[0] / 2 - 2.0 - 1.27
        h['display_socket'] = box(hx - 1.27, yb, cz - 7 * 2.54, hx + 1.27, yb + 2.5, cz + 7 * 2.54) \
            + box(hx - 0.32, yb + 2.5, cz - 7 * 2.54 + 0.9, hx + 0.32, yb + 8.4, cz + 7 * 2.54 - 0.9)
        h['display_sd'] = box(cx - DISP_PCB[0] / 2 + 27.7, yb, cz - DISP_PCB[1] / 2 + 0.5,
                              cx - DISP_PCB[0] / 2 + 57.7, yb + 3.0, cz - DISP_PCB[1] / 2 + 19.5)
    # the speaker against the grille, its magnet inside
    sy, sz = SPK_C
    xi = W - WALL
    cyl_x = lambda r, x0, x1: Manifold.cylinder(x1 - x0, r, quality=SEG).rotate([0, 90, 0]).translate([x0, sy, sz])
    h['speaker'] = cyl_x(SPEAKER[0] / 2, xi - 2.5, xi) + cyl_x(SPEAKER[0] / 2 - 3, xi - 3.0, xi - 2.49)
    h['speaker_magnet'] = cyl_x(7.5, xi - SPEAKER[1], xi - 2.99)
    # the amplifier, stuck flat on the floor at the front left, pins up
    ax0, ay0, fz = WALL + 1.0, board_y0 + 12.0, Z0 + FLOOR      # behind the front guides
    h['amp_pcb'] = box(ax0, ay0, fz, ax0 + AMP[0], ay0 + AMP[1], fz + 1.6, 1.0)
    h['amp_header'] = box(ax0 + 1.5, ay0 + 1.2, fz + 1.6, ax0 + AMP[0] - 1.5, ay0 + 3.7, fz + 4.1)
    h['amp_pins'] = box(ax0 + 2.0, ay0 + 2.15, fz + 4.1, ax0 + AMP[0] - 2.0, ay0 + 2.75, fz + 10.0)
    # the switches in their pockets: the power button's, and the grey buttons' two
    for name, at in (('power', [ROUND_KEY[:2]]), ('box', GREY_KEYS)):
        for part, m in switch_shape().items():
            h[f'{name}_{part}'] = sum((on_slope(m.translate([u, v, switch_w])) for u, v in at), Manifold())
    h['amp_terminal'] = box(ax0 + 4.0, ay0 + AMP[1] - 7.5, fz + 1.6, ax0 + AMP[0] - 4.0, ay0 + AMP[1] - 0.5, fz + 9.5)
    return h


HARDWARE_COLOURS = {
    'esp32_pcb': '#23272e', 'esp32_module': '#c3c8cf', 'esp32_usb': '#d9dde2', 'esp32_buttons': '#e9e9e9',
    'esp32_header': '#111316', 'esp32_pins': '#d8b04a', 'display_pcb': '#2a5fb0', 'display_glass': '#121418',
    'display_socket': '#f2f2ee', 'display_sd': '#b9bec6', 'speaker': '#2d2f33', 'speaker_magnet': '#a9aeb5', 'amp_pcb': '#33337a',
    'power_switch': '#2a2d33', 'power_plunger': '#a9adb8', 'power_legs': '#d9dde2',
    'box_switch': '#2a2d33', 'box_plunger': '#a9adb8', 'box_legs': '#d9dde2', 'amp_header': '#111316', 'amp_pins': '#d8b04a', 'amp_terminal': '#3c9a52',
}


# colour schemes, for the previews and the filament: the same parts either way
PALETTES = {
    # the game's sprite
    'game': {
        'body': '#eef1f5', 'screen_bezel': '#1c2744', 'screen_holder': '#1c2744', 'keyboard': '#eef1f5', 'key_panel': '#1e2b52',
        'keys': '#b9c0cc',
        'keys_accent': '#72e3ea', 'button': '#b46be2', 'lid': '#4f78a6', 'plunger_1': '#4f78a6', 'plunger_2': '#4f78a6',
        'foot': '#3f70a8', 'stem': '#1c2744',
    },
    # the Material Palenight editor theme's selection and accents, on the light
    # warm grey of an American SNES
    'palenight': {
        'body': '#c8c7c3', 'screen_bezel': '#1b1e2b', 'screen_holder': '#1b1e2b', 'keyboard': '#c8c7c3', 'key_panel': '#202331', 'keys': '#676e95',
        'keys_accent': '#89ddff', 'button': '#c792ea', 'lid': '#444267', 'plunger_1': '#c792ea', 'plunger_2': '#c792ea',
        'foot': '#444267', 'stem': '#1b1e2b',
    },
}
COLOURS = PALETTES['game']

# how each part lies on the bed in the print/ set: (rotation in degrees about x, y, z)
PRINT_POSE = {
    'body': (0, 0, 0), 'lid': (180, 0, 0), 'foot': (0, 0, 0), 'stem': (0, 0, 0), 'plunger_1': (180, 0, 0), 'plunger_2': (180, 0, 0),
    'screen_bezel': (-90, 0, 0), 'screen_holder': (-90, 0, 0), 'keyboard': (0, 0, 0), 'keys': (-DECK_SLOPE, 0, 0),
    'button': (-DECK_SLOPE, 0, 0), 'key_panel': (-DECK_SLOPE, 0, 0), 'keys_accent': (-DECK_SLOPE, 0, 0),
}


def mesh(m):
    mm = m.to_mesh()
    return trimesh.Trimesh(vertices=np.asarray(mm.vert_properties)[:, :3], faces=np.asarray(mm.tri_verts), process=True)


def write(parts, folder, pose):
    os.makedirs(folder, exist_ok=True)
    meshes = {}
    for name, m in parts.items():
        if pose:
            m = m.rotate(list(PRINT_POSE[name]))
            lo = np.asarray(m.bounding_box())[:3]
            m = m.translate([-lo[0], -lo[1], -lo[2]])
        t = mesh(m)
        assert t.is_watertight, name
        t.export(os.path.join(folder, f'{name}.stl'))
        meshes[name] = t
    return meshes


def main():
    out = sys.argv[1] if len(sys.argv) > 1 and not sys.argv[1].startswith('--') else STL_DIR
    exact = make(0.0)
    for a in exact:
        for b in exact:
            if a < b:
                v = (exact[a] ^ exact[b]).volume()
                assert v < 1e-3, f'{a} and {b} overlap by {v:.3f} mm³'
    multi = write(exact, os.path.join(out, 'multicolor'), pose=False)
    if '--hardware' in sys.argv:
        write(hardware(), sys.argv[sys.argv.index('--hardware') + 1], pose=False)
    write(make(FIT), os.path.join(out, 'print'), pose=True)
    lo, hi = np.min([m.bounds[0] for m in multi.values()], axis=0), np.max([m.bounds[1] for m in multi.values()], axis=0)
    print(f'case: {hi[0] - lo[0]:.0f} x {hi[1] - lo[1]:.0f} x {hi[2] - lo[2]:.0f} mm (w x d x h)')
    for name, t in multi.items():
        print(f'  {name:13s} {t.volume / 1000:6.1f} cm³')
    print(f'board platform at {Z0 + shelf:.1f} mm, USB centre {usb_z:.1f} mm above the table')


if __name__ == '__main__':
    main()
