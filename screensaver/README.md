# The PC's screen as a Linux screensaver

Shows Box 1 of your save on the Pokémon Center PC's screen (the ESP32's,
`esp32/core/src/screen.rs`) on every monitor, on any Wayland compositor with
layer shell (Hyprland, Sway). A key, a click or the mouse closes it.

The save is `ds-save.sav` in the link's data folder: `link/server.py` keeps a
copy each time the DSi opens its save or makes a trade.

```sh
TAMAPOKE_LINK_DATA=~/.local/share/tamapoke-link python3 tools/esp32_pack.py --out ~/.local/share/tamapoke-pc-screen/pack   # sprites and tables, once
python3 tools/box_icons.py --out ~/.local/share/tamapoke-pc-screen/pack   # the game's box icons, once
cd screensaver && cargo build --release && install -Dm755 target/release/tamapoke-pc-screen ~/.local/bin/
tamapoke-pc-screen --check     # what it would show
tamapoke-pc-screen --box 2     # another box
```

Without `icons.pak` it shows the pack's animated sprites, as the ESP32 does.
