# TamaPoke Link on an ESP32-S3

TamaPoke Link without the Mac: a small ESP32-S3 board on your Wi-Fi does what
`link/server.py` does, so the DSi app and the watch app trade Pokémon with no
computer on. The Mac is needed once, to build the data pack (game tables,
Pokédex, maps and art) and to write both apps' settings.

Board: Espressif's **ESP32-S3-DevKitC-1-N16R8** (the ESP32-S3-WROOM-1-N16R8
module: 16 MB quad flash, 8 MB octal PSRAM). The firmware is set up for that
memory; GPIO35 to 37 belong to the PSRAM and aren't used.

## What's here

| Folder | What |
| --- | --- |
| `core/` | Everything but the hardware: PK5 records, the save file, the Pokémon logic, every route of both apps, HTTP. Runs on the Mac too. |
| `host/` | The core as a Mac program (`tamapoke-link-host serve`), for the tests and for running the DSi app on the Mac. |
| `device/` | The firmware: Wi-Fi, setup page, LittleFS, NVS, SNTP, mDNS, BOOT button, power button, box buttons, the screen and the boot sound. |
| `case/` | The Pokémon Center PC case, with STL files to print and a build manual (`case/manual/index.html`). |
| `tests/` | Fixtures (a made-up save and tables), the replay against `link/server.py`, the soak test. |
| `pack/` | The data pack, built by `tools/esp32_pack.py` (made from your ROM: not committed). |

## One-time setup on the Mac

```sh
cargo install espup ldproxy espflash --locked
espup install --targets esp32s3          # writes ~/export-esp.sh
python3 -m pip install --user littlefs-python ndspy    # ndspy: the boot sound from the ROM
```

## Build and flash

1. **The data pack.** The Link server must have read the game once (its cache
   in `~/Library/Application Support/TamaPoke Link/`). This fetches the art
   (a few minutes the first time), then writes the pack to the board over USB:

   ```sh
   python3 tools/esp32_pack.py --flash
   ```

   Pictures that couldn't be fetched are left out, and the DSi asks again later;
   run it again to add them. Flashing the pack keeps the state and the Wi-Fi.

   With the DSi's SD card in (or `--rom path/to/game.nds`), the pack also gets
   the game's PC sound for the boot (see *The boot sound* below).

2. **The firmware.** Plug the board's USB port marked *USB* or *UART* in, then:

   ```sh
   . ~/export-esp.sh
   cd esp32/device && cargo run --release
   ```

   For the bigger case with the 3.2-inch display (ILI9341), add
   `--features screen-3in`.

   The first build downloads and builds ESP-IDF (15 to 30 minutes). `cargo run`
   flashes with `partitions.csv` and opens the serial console. If the board
   isn't found, hold BOOT, press RST, release BOOT, and try again.

3. **Wi-Fi.** On first boot the board opens the Wi-Fi **TamaPoke-Setup**. Join
   it with a phone and open <http://192.168.71.1/>, choose your network (2.4 GHz,
   the one the DSi uses) and save. The board restarts and joins it; the serial
   console prints its address and both tokens.

4. **Reserve the address** in your router (DHCP reservation), because the DSi
   app is set up with it.

5. **Point both apps at it.** Press BOOT once (the setup page opens for 5
   minutes), plug in the DSi's SD card, then:

   ```sh
   python3 tools/esp32_config.py --device <the board's address>
   ```

   It writes `watch/Link.xcconfig` (rebuild the watch app after) and
   `tamapoke/link.ini` on the card. The DSi app also finds the board on its own
   by broadcast.

## The screen

A 2-inch 320 × 240 IPS SPI display (Waveshare's "2inch LCD Module", ST7789)
shows the boxes of the save the DSi last opened, one at a time, with each
Pokémon's animated sprite, the way the game shows a box. It starts on the first;
the two grey buttons turn to the others (see *The box buttons* below). It
changes as soon as the DSi opens a save or a trade is committed, and after a
restart it shows the box it was on. Each box has the look of the wallpaper it has
in the game (the save says which; `core/src/screen/wallpaper.rs` draws them). `case/` has the Pokémon Center PC it fits in.

![the box on the screen](screen-preview.gif)

| Display | ESP32-S3 |
| --- | --- |
| VCC | 3V3 |
| GND | GND |
| DIN | GPIO11 |
| CLK | GPIO12 |
| CS | GPIO10 |
| DC | GPIO9 |
| RST | GPIO14 |
| BL | GPIO13 |

The link works without the display too. If the picture is upside down, change
`MADCTL` in `device/src/lcd.rs` to `0xB0`. If it's noisy, lower `SPI_HZ`.
To see the screen on the Mac:

```sh
target/release/tamapoke-link-host render pack /tmp/box --save my.sav   # writes /tmp/box-000.ppm; --box 5 for another box
```

## The boot animation and the boot sound

When it's switched on, the screen turns on like an old CRT set: black, a dot
of light, a bright line across the middle, then the picture opens out of it
washed out and slowly warms up to full colour, with a rolling bar and dark
corners that fade as the tube settles. Fine scanlines stay on all the time, the
same all over the screen, as on a real CRT (`CrtFilter` in
`core/src/screen.rs`: change `SCANLINE` there to make the lines lighter or
darker). The picture is the box it
showed before it was switched off, with "Joining the Wi-Fi..." along the
bottom until the link is up.

![the boot animation](boot-preview.gif)

With a speaker it plays the game's PC sound as it boots. The sound isn't in
this project: `tools/esp32_pack.py` reads it from your own copy of the game.
DS games keep sound effects as note sequences on sampled instruments, so
`tools/nds_sound.py` plays the sequence into a 22 kHz recording on the Mac,
which goes into the pack as `boot.pcm`. The pack tool picks the sound by its
name in the game's sound archive. To pick another:

```sh
python3 tools/nds_sound.py game.nds --list PC            # the names with PC in them
python3 tools/nds_sound.py game.nds NAME /tmp/try.wav    # listen to one
python3 tools/esp32_pack.py --flash --boot-sound NAME
```

The speaker needs an I2S amplifier board (MAX98357A) and a small speaker
(28 mm, 4 or 8 Ω, about 1 W). Without them, or without the sound in the pack,
the link boots in silence.

| Amplifier | ESP32-S3 |
| --- | --- |
| VIN | 5V |
| GND | GND |
| BCLK | GPIO4 |
| LRC | GPIO5 |
| DIN | GPIO6 |

The speaker goes to the amplifier's + and − (not to ground). Leave GAIN and SD
unconnected. `VOLUME` in `device/src/audio.rs` sets the loudness. To see the
animation on the Mac:

```sh
target/release/tamapoke-link-host render pack /tmp/boot --boot --frames 100   # over the demo box
target/release/tamapoke-link-host render pack /tmp/off --off --frames 20       # switching off
target/release/tamapoke-link-host render pack /tmp/turn --demo --turn --frames 130   # the next box and back, 40 ms a frame
```

`--no-crt` renders without the scanlines.

## The power button

The case's big round button presses a silent switch with a silicone dome
(8 × 8 × 5 mm, see `case/README.md`) between GPIO7 and GND (either way round).

- **Hold 2 seconds:** the screen switches off like a CRT (the picture squeezes
  into a line, the line into a dot, the dot fades), then the board goes into
  deep sleep: no Wi-Fi, no screen. The state is saved as it goes.
- **Press:** it wakes and boots, with the warm-up and the sound.

USB still powers it while it sleeps, so it's asleep, not unplugged: unplugging
it and plugging it back in also starts it. Without a switch on GPIO7 nothing
changes (the pin has a pull-up).

## The box buttons

The case's two grey buttons press silent switches like the power button's: the
left one between GPIO15 and GND, the right one between GPIO16 and GND.

- **Press:** the box to the left, or to the right. After box 24 comes box 1.
- **Hold:** it keeps going, about three boxes a second.

The new box slides in from its side (`slide` in `core/src/screen.rs`;
`SLIDE_MS` sets how long it takes) and its arrow on the screen lights up. It
comes in with a Poké Ball in each place, and the sprites follow over the next
moments. A press during the slide goes straight on to the next box.

![turning the boxes](turn-preview.gif)

The buttons have a thread of their own (`device/src/keys.rs`), so they answer while
a DSi or a watch is talking to the link. The box on the screen is remembered
through a restart. After an update from older firmware there's only the first
box until the DSi opens the save again. Without the switches nothing changes.

## The BOOT button

- **Press once:** <http://tamapoke.local:8642/setup> (or the address) shows the
  tokens, the date and the pack for 5 minutes, and lets you change the Wi-Fi.
- **Hold 10 seconds:** forget the Wi-Fi and open TamaPoke-Setup again. The
  tokens, the state and the pack stay.

## Tests (on the Mac, no board needed)

```sh
cd esp32
cargo test                         # core against values from link/*.py
python3 tests/replay.py            # 124 requests to link/server.py and the core: byte for byte
python3 tests/soak.py              # 50 trade cycles, power cuts between prepare and commit
python3 tests/gen_golden.py        # after changing link/*.py: new golden values
```

`replay.py` runs both servers with the same fixed clock, random seed and UUIDs,
so even Pokémon made from watch data must come out identical.

## Where the device differs from `link/server.py`

- Requests that make the Python server raise an exception outside its error
  handling (bad JSON from the watch, a malformed `where`) drop the connection
  there; the device answers 400 with the reason.
- Art the pack doesn't have answers 503 (the DSi asks again next time) rather
  than an empty picture (which the DSi would keep for good).
- At most 2 saves are open at once (3 on the Mac), for the PSRAM.
- GET on other paths answers 404 (the Mac's web page isn't on the board).
- Messages that tell you what to do name `tools/esp32_config.py` and the data
  pack instead of `server.py`.
- "Today" (the met date of Pokémon made from watch data) comes from internet
  time with the phone's time zone from the setup page. Without internet it is
  the last date the board knew, stored every hour.
