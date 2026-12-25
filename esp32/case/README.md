# The Pokémon Center PC case

A case for TamaPoke Link's ESP32-S3, shaped like the PC in the Pokémon Centers
of Black 2 / White 2, with a slanted keyboard under the screen like an old
terminal's. On it are the game PC's keys: two grey buttons, three cyan keys and
a big round purple button. The grey ones go to the box on the left or on the
right, the round one is the power button (hold it to turn the PC off, press it
to turn it on again), and the cyan ones are only for looks. It's 66 × 122 × 144 mm. Its screen is
a real one: a 2-inch display that shows the boxes of your save. A small
speaker behind the grille in the right side plays the game's PC sound when it
boots (see `esp32/README.md`).

![preview](preview.png)

The display sits in a pocket in the front wall, behind a window in the navy
bezel; two bars hold it in from behind. The keyboard is a wedge in the body's
colour, glued into a slot below the screen, with a navy panel set into its top
and the same white border around it as around the screen. Under the round
button is a silent 8 × 8 × 5 mm switch with a silicone dome in a pocket, so it
presses softly and doesn't click; the button's flange is held in under the panel, and the switch's two wires run back through a channel and
a hole in the front wall into the body. The two grey buttons work the same way,
each over a switch of its own, with a groove between their pockets for the wire
that joins their grounds. The board lies on a ridge inside, near the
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
- three silent 8 × 8 mm switches with a silicone dome, 5 mm tall with the dome,
  4 pins (see *The switches* below);
- a 28 mm round speaker, at most 5.5 mm deep, and a MAX98357A amplifier board.

Measure yours, change `BOARD_*`, `ANTENNA_OUT`, `BUTTONS`, `DISP_*`, `SPEAKER` and `SWITCH` at the top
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

## The switches

The three buttons press silent switches with a dome of conductive silicone, like
a game controller's, not the common clicky 6 × 6 mm ones. The case is made for
[this one on AliExpress](https://www.aliexpress.com/item/1005004588874318.html):
8 × 8 × 5 mm, 4 pins, a black body and a grey dome. Others sell it as "G77
conductive silicone" or, in Brazil, "KLT-112 emborrachada 8x8". Adafruit's 3101
looks the same. Some listings sell a 2-pin version too: pick 4 pins.

Measure one before printing `keyboard`, from its bottom to the top of the dome.
4.8 to 5.2 mm fits. If it's taller, the cap would hold it down: set the third
number of `SWITCH` in `make_case.py` to your height and run it again. If it's
shorter, put a piece of card under it.

The dome goes down 1 to 2 mm, so there's room for that under each button, and
the grey ones stand 1 mm higher than the cyan ones to stay above the panel when
pressed.

## The 3-inch version

![the 3.2-inch version](preview-3in.png)

The same PC, 1.6 times bigger, for a 3.2-inch display: LCD wiki's 3.2-inch SPI
module with an ILI9341 (MSP3217, or MSP3218 with an unused touch panel; its
board 89.30 × 55.04 mm, from its outline drawing). It's 106 × 195 × 229 mm.
The display is 320 × 240 like the 2-inch one, so the picture is the same, only
bigger. Its picture is 2.95 mm off-centre on its board (towards the end
without the header), so the board sits 2.95 mm to the right in its pocket and
the picture is in the middle of the bezel. The bought parts, the walls, the clearances, the three switches and the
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
| keys (the two box buttons) | light grey |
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
  key panel drops into a recess on top of the keyboard, and the cyan keys each
  into a 1 mm socket in the panel. Glue-in
  parts have 0.15 mm of clearance.
- **AMS (multicolour):** use `stl/multicolor/`, where every part is in place
  and they share one origin. Select `body`, `screen_bezel` and `keyboard`
  together, and drop them into Bambu Studio. Say yes to "load as a single
  object with multiple parts", then give each part its filament. Do the same
  with `key_panel` and `keys_accent`, turned to lie flat: the panel goes on after
  the switches. Print the lid, the stem, the foot, the screen holder, the round
  `button` and the grey `keys` (they move) on their own.

Settings: 0.2 mm layers, 3 walls, 15 % infill. Print the body standing up as
it is in the file, and the lid upside down (as in `print/`).

## Putting it together

The manual has the pictures. In short:

1. Glue the stem into the socket in the foot, then the body onto the stem's peg.
2. Glue the bezel into its recess.
3. Plug the display's cable in, push the display into its pocket from inside,
   glass first, socket on the right (seen from the front), and press the two
   holder bars in behind it.
4. Feed the wires' bare ends from inside the body through the holes in the
   slot under the screen and the keyboard's tongue, up into the three pockets
   (their sockets don't fit through). Trim the switches' legs to about 2 mm, solder the
   wires to them (opposite corners), join the two grey buttons' grounds in the groove, and
   press the switches in, dome up, legs to the left and right. Drop the round and the grey buttons in over them,
   flange down, unglued. Glue the navy key panel into the recess (it holds the
   buttons in) and the cyan keys into their sockets. Glue the keyboard's tongue
   into the slot.
5. Screw the speaker's wires into the amplifier. Glue the speaker against the
   grille on its ledge, and tape the amplifier to the floor at the front left.
6. Wire the display, the amplifier, the power switch (GPIO7 and GND) and the
   box buttons (left GPIO15, right GPIO16, and GND) to the board's pins
   (`esp32/README.md` has the pins).
7. Lay the board on the ridge between its four guides, USB ports at the back.
8. Press the lid on and drop the two caps into its holes. The cap over the
   button marked BOOT opens the setup page.

### From the version with clicky 6 × 6 mm switches

Print `keyboard` and `keys` again (and `key_panel` and `keys_accent` if they're
glued into the old keyboard). The other parts, the wiring and the firmware stay
the same.

### From the version whose grey buttons didn't press

Print `keyboard`, `key_panel` and `keys` again (and `keys_accent` if they're
glued into the old panel), and flash the new firmware. The body can stay: drill
two 3.2 mm holes through the slot under the screen, where the new `body` has
them.

| | From the body's left side | Above the body's bottom |
| --- | --- | --- |
| 2-inch | 12.5 and 24 mm | 18.9 mm |
| 3.2-inch | 20 and 38.4 mm | 35.4 mm |
