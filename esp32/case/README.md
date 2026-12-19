# The Pokémon Center PC case

A case for TamaPoke Link's ESP32-S3, shaped like the PC in the Pokémon Centers
of Black 2 / White 2, with a slanted keyboard under the screen like an old
terminal's. On it are the game PC's keys: two grey buttons, three cyan keys and
a big round purple button. The round one is the power button (hold it to turn
the PC off, press it to turn it on again); the others are only for looks. It's 66 × 122 × 144 mm. Its screen is
a real one: a 2-inch display that shows the first box of your save. A small
speaker behind the grille in the right side plays the game's PC sound when it
boots (see `esp32/README.md`).

![preview](preview.png)

The display sits in a pocket in the front wall, behind a window in the navy
bezel; two bars hold it in from behind. The keyboard is a wedge in the body's
colour, glued into a slot below the screen, with a navy panel set into its top
and the same white border around it as around the screen. Under the round
button is a 6 × 6 mm tactile switch in a pocket; the button's flange is held
in under the panel, and the switch's two wires run back through a channel and
a hole in the front wall into the body. The board lies on a ridge inside, near the
top, with its pin rows free on both sides for the wires, and its USB ports
come out through the back. The speaker rests on a ledge between two posts
inside the right wall, and the amplifier is taped to the floor. Two capped
plungers through the lid press the board's BOOT and RST buttons. The lid pulls
off.

**The build manual** (`manual/index.html`) walks through it step by step, with
exploded views, the wiring and the flashing.

## Before printing: measure the parts

`make_case.py` assumes:

- Espressif's ESP32-S3-DevKitC-1-N16R8 (v1.1), from Espressif's dimension
  drawing: 62.74 × 25.40 mm, the WROOM-1 module's antenna sticking out 6.4 mm
  past the far end, header pins pointing down, BOOT and RST about 13.9 mm from
  the USB end and about 5 mm either side of the middle. Espressif's own
  has two micro-USB ports; the 30 × 12 mm opening in the back also takes
  USB-C plugs, so copies with USB-C fit if their size and buttons match.
  Boards from other makers often differ;
- Waveshare's 2inch LCD Module (ST7789, 320 × 240, IPS): a 58 × 35 mm board,
  4 mm from the front of the glass to the back of the board, a 40.8 × 30.6 mm
  picture centred on the board;
- a 28 mm round speaker, at most 5.5 mm deep, and a MAX98357A amplifier board.

Measure yours, change `BOARD_*`, `ANTENNA_OUT`, `BUTTONS`, `DISP_*` and `SPEAKER` at the top
of the script (`DISP_ACTIVE_OFFSET` if the picture isn't centred on the board:
the pocket then moves the board so the picture stays in the middle of the bezel),
and run it again. The keyboard's size, slope and key rows are there too
(`DECK_*`, `KEY_*`).

```sh
python3 -m pip install --user manifold3d trimesh numpy pillow
python3 esp32/case/make_case.py
python3 esp32/case/make_manual.py      # the manual's pictures, from the same geometry
python3 esp32/case/make_manual.py --pdf   # manual/build-guide.pdf and build-guide-3in.pdf (needs Chrome)
```

## The 3-inch version

![the 3.2-inch version](preview-3in.png)

The same PC, 1.6 times bigger, for a 3.2-inch display: LCD wiki's 3.2-inch SPI
module with an ILI9341 (MSP3217, or MSP3218 with an unused touch panel; its
board 89.30 × 55.04 mm, from its outline drawing). It's 106 × 195 × 229 mm.
The display is 320 × 240 like the 2-inch one, so the picture is the same, only
bigger. Its picture is 2.95 mm off-centre on its board (towards the end
without the header), so the board sits 2.95 mm to the right in its pocket and
the picture is in the middle of the bezel. The bought parts, the walls, the clearances, the power switch and the
speaker keep their sizes.

```sh
python3 esp32/case/make_case.py --screen 3.2                    # writes esp32/case/stl-3in/
python3 esp32/case/make_manual.py --preview game --screen 3.2   # preview-3in.png
```

It needs a 256 mm bed: the foot is 173 mm long and the body 174 mm tall.

- The display goes in with its pin header on the right (seen from the front).
  The holder is four short pads at the corners, clear of the SD socket on the
  display's back.
- The wiring is the same, with these names on the 3.2-inch display:
  SDI(MOSI) for DIN, SCK for CLK, RESET for RST, LED for BL. Leave SDO(MISO)
  and T_* unconnected.
- Flash with `cargo run --release --features screen-3in`. `MADCTL` 0xE8 in
  `lcd.rs` turns the picture round.

## Printing

`stl/print/` has every part laid flat, ready for Bambu Studio. No supports are
needed. Colours taken from the game's sprite:

| Part | Colour |
| --- | --- |
| body, keyboard | white |
| lid, plunger_1, plunger_2 | blue-grey |
| foot | mid blue |
| stem, screen_bezel, screen_holder, key_panel | navy |
| keys (the two buttons) | light grey |
| keys_accent (the three slanted keys) | cyan |
| button (the big round one) | purple |

### Palenight

The same parts in the colours of the Material Palenight editor theme, on the
light warm grey of an American SNES:

![palenight](preview-palenight.png)

| Part | Colour |
| --- | --- |
| body | SNES grey `#c8c7c3` (a light warm grey) |
| lid, foot | selection `#444267` (a dusky purple-grey) |
| stem, screen_bezel, screen_holder | darkest `#1b1e2b` (near black, blue-tinted) |
| keyboard | SNES grey `#c8c7c3`, like the body |
| key_panel | `#202331` (or the same near black) |
| keys | comment grey `#676e95` |
| keys_accent | cyan `#89ddff` (pale sky blue) |
| button, plunger_1, plunger_2 | purple `#c792ea` (lavender) |

Filaments come in fixed colours, so pick the nearest: a dark blue-grey or
light grey for the body, a muted purple-grey for the lid and the foot, and a
pale sky blue for the slanted keys, and a lavender for the round button and the
caps. To see another scheme, add it to `PALETTES` in
`make_case.py` and run `python3 esp32/case/make_manual.py --preview NAME`.

### Single colour or AMS

- **Single colour:** print each part in its colour and glue them together. The
  key panel drops into a recess on top of the keyboard, and the keys each into
  a 1 mm socket in the panel. Glue-in
  parts have 0.15 mm of clearance.
- **AMS (multicolour):** use `stl/multicolor/`, where every part is in place
  and they share one origin. Select `body`, `screen_bezel`, `keyboard`, `key_panel`, `keys`,
  `keys_accent` together, and drop them into Bambu Studio. Say yes
  to "load as a single object with multiple parts", then give each part its
  filament. Print the lid, the stem, the foot, the screen holder and the round
  `button` (it moves) on their own.

Settings: 0.2 mm layers, 3 walls, 15 % infill. Print the body standing up as
it is in the file, and the lid upside down (as in `print/`).

## Putting it together

The manual has the pictures. In short:

1. Glue the stem into the socket in the foot, then the body onto the stem's peg.
2. Glue the bezel into its recess.
3. Plug the display's cable in, push the display into its pocket from inside,
   glass first, socket on the right (seen from the front), and press the two
   holder bars in behind it.
4. Solder two wires to the tactile switch (opposite corners), feed them down
   the keyboard's channel and press the switch into its pocket. Drop the round
   button in over it, flange down, unglued. Glue the navy key panel into the
   recess (it holds the button in) and the other keys into their sockets. Pass
   the wires through the hole behind the slot under the screen and glue the
   keyboard's tongue into the slot.
5. Screw the speaker's wires into the amplifier. Glue the speaker against the
   grille on its ledge, and tape the amplifier to the floor at the front left.
6. Wire the display, the amplifier and the power switch (GPIO7 and GND) to
   the board's pins
   (`esp32/README.md` has the pins).
7. Lay the board on the ridge between its four guides, USB ports at the back.
8. Press the lid on and drop the two caps into its holes. The cap over the
   button marked BOOT opens the setup page.
