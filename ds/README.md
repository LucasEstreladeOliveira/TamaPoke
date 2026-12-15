# TamaPoke Link for DSi

Manage a **Pokémon Boundless Black 2** save from the DSi itself: pick the save on
the SD card, and the DSi joins your Wi-Fi and works with
[TamaPoke Link](../link/README.md) on your Mac. It's the Mac page's work, from the
DSi: send Pokémon to the Apple Watch, bring watch Pokémon to the PC, and put the
ones that came back into a box, with no SD card trips to the Mac.

```
Pokémon save on the DSi's SD card  ⇄  DSi app  ⇄  Wi-Fi  ⇄  link/server.py on the Mac  ⇄  Apple Watch
```

The Mac stays in the middle: the watch can't accept connections, and the Mac
already holds the Pokémon logic, the game tables from your ROM, and the queues
between save and watch. The DSi sends the save to the Mac once, the Mac works out
each change, and the DSi writes it to its own card.

## Set up (once)

1. **Build it** (needs only Docker):
   ```
   ds/build.sh            # -> ds/TamaPokeLink.nds
   ```
   It uses the [BlocksDS](https://blocksds.skylyrac.net) toolchain image, with
   libnds and DSWiFi rebuilt from newer upstream commits (`ds/Dockerfile`: the
   image's DSWiFi crashed the DSi as soon as the app sent data). The first build
   makes that image, which takes about a minute.
2. **Put it on the card.** With the DSi's SD card in the Mac:
   ```
   python3 link/server.py --ds-setup
   ```
   This copies `TamaPokeLink.nds` next to your games (`roms/nds/`) and writes
   `tamapoke/link.ini` with the Mac's address and the DSi's token. The token is
   a secret, separate from the watch's.
3. **Wi-Fi on the DSi:** System Settings → Internet → Connection Settings. WPA2
   networks go under **Advanced Setup (connections 4–6)**, and the app uses the
   DSi's own saved connections. The DSi and the Mac must be on the same network.

## Use

1. On the Mac: `python3 link/server.py` (the same server the page and the watch use).
2. On the DSi: open **TamaPoke Link** from TWiLight Menu++ and pick the save.
   Saves are found anywhere on the card; Boundless ones are listed first.
3. It joins the Wi-Fi, finds the Mac, and sends it the save (1 MB, a few seconds).

The bottom screen has six tabs (**L/R** or tap):

| Tab | Shows | **A** on one |
|---|---|---|
| **PARTY** | your party | send it to the watch |
| **BOXES** | the 24 PC boxes, 6×5 like the game (◀▶ at the edges change box) | send it to the watch |
| **WATCH** | the watch's team, as of its last sync | bring it to the PC (or keep it there) |
| **MOVING** | Pokémon on their way to the watch, and ones back from it | put back in your box / put in a box (**X**: all) |
| **LOG** | what happened, newest first | |
| **DEX** | every Pokémon in Boundless Black 2 (◀▶ page through) | open its entry |

The top screen shows the selected Pokémon: portrait, level, nature (with the
stat it raises ▲ and lowers ▼), ability, item, trainer, its moves (like the
games' move buttons: coloured by type, with PP, which turns yellow, orange and
red as it runs low), and base stats, IVs, EVs and real stats. The bottom screen's
lists show each Pokémon's sprite, idling the way it does on the watch. **SELECT** refreshes what the watch did, and the app also
refreshes by itself every 20 seconds. **START** opens the menu: refresh, choose
another save, Mac address, exit.

**Y** on a Pokémon in the party, a box or the watch opens its Pokédex entry.

The Pokédex shows each entry's types and base stats, and a Poké Ball beside the
ones in your save or on the watch. Its entry has two pages (**X** or tap to switch,
**B** back to the list):

- **WHERE**: every place to find it, with the method, odds, levels and when
  (story, post-game, Johto), including gifts, legendaries and the Warp Ride. The
  top screen marks them on a map of Unova or Johto and says how to make special
  ones appear.
- **EVOLUTION**: each step of its family with what it takes (a level, a stone,
  friendship, an item, a time of day...). **A** opens the other Pokémon.

The rules are the page's (see [`link/README.md`](../link/README.md)): what goes
to the watch, how it comes back, which species can go.

## Safety

Every change to the save:

1. The Mac prepares it on its copy and sends only the bytes that change, with a
   CRC-32 of the result. The DSi applies them to a copy in memory and checks it.
2. The DSi copies the save to `tamapoke/backups/` on the card (the last 10 per save).
3. It notes the change in `tamapoke/journal.txt`, writes the save in place, and
   reads the whole file back. If the CRC differs, it puts the original back and
   cancels the change.
4. Only then does the Mac record the move (the outbox for the watch, or the
   Pokémon leaving the inbox). Until then, whatever is moving is held: the watch
   doesn't get it and the page can't touch it.

If the Wi-Fi drops between writing and telling the Mac, the journal settles it the
next time the app connects. The Mac then records it if the card was written, and
drops it if not. Nothing is lost or doubled.

The save is still checked the Mac's way before anything changes: block
checksums, both copies, and Boundless's anti-tamper seal. A file that isn't a
Boundless Black 2 save is refused.

## When something's wrong

- **"Can't reach the Mac"**: is `link/server.py` running? If the Mac's address
  changed, the app asks the network for it by itself (a broadcast the server
  answers). You can also type it under START → Mac address.
- **"The Mac doesn't know this DSi"**: run `--ds-setup` again with the card in the Mac.
- **Wi-Fi fails**: check the connection in System Settings → Internet (connection
  test). The DSi reaches 2.4 GHz networks only.

## How it's built

| Path | What |
|---|---|
| `source/app.c` | screens, buttons, and the flows (connect, change, settle) |
| `source/link.c` | reads the Mac's answers (plain text, one record per line) |
| `source/net.c` | a small HTTP/1.0 client and the broadcast to find the Mac |
| `source/store.c` | the SD card: saves, backups, journal, settings, portrait cache |
| `source/gfx.c` | drawing in two 15-bit framebuffers (text, panels, portraits) |
| `source/main.c` | the DSi itself: screens, buttons, Wi-Fi (DSWiFi, DSi mode for WPA2) |
| `tools/make_font.py` | `source/font.h` from the 6×8 font in `tools/` |
| `tools/make_icon.py` | `icon.bmp`, the watch app's pixel-art icon at DS size |
| `test/` | runs the app on a Mac against the real server and saves screenshots |

Pokémon portraits and sprites are the same PMD SpriteCollab art the page and the
watch use. The Mac fetches them, crops and shrinks them, and the DSi keeps them in
`tamapoke/portraits/` and `tamapoke/sprites/`. Move types come from your ROM, like
the rest of the game's tables: `--ds-setup` reads them again from the card.

The Pokédex comes from the hack's official documentation
([magickappy.github.io/boundless-black-2/docs](https://magickappy.github.io/boundless-black-2/docs/)),
which the Mac downloads at most once a week and keeps in its data folder
(`link/dex.py`); nothing from it is in this repository. The maps are TamaPoke's own
schematic drawing, not the game's town map: `link/dexmap.py` places each town,
route and cave and draws the land around them. The DSi keeps them in
`tamapoke/maps/`.

Everything except `main.c` is portable C, so it runs on a Mac too. With the server
running, `ds/test/run.sh <sd-root/> <script> <out-dir>` plays a script of button
presses and saves both screens as PNGs (see `test/host.c`). Use a copy of a save
for it, not your card.

The server side is in `link/server.py` under "the DSi app": `/api/ds/…`,
plain-text answers, and a token.

## Limits

- Only Pokémon Boundless Black 2 saves, as with the page.
- The Pokédex needs the Mac to have downloaded the docs once (it does when the
  server starts). The maps are schematic: places are where they are roughly, not
  to scale. The Warp Ride, the Plasma Frigate and the Ultra Deep Sea aren't on them.
- The Mac has to be running `link/server.py`, on the same Wi-Fi.
- Watch syncs happen on the watch (the team card's **Sync with PC**). The DSi sees
  the result.
- WPA2 networks need DSi mode, which is how TWiLight Menu++ starts the app. On a
  DS or DS Lite, only open and WEP networks work.

## Credits

Built with [BlocksDS](https://blocksds.skylyrac.net) (libnds: Zlib) and
[DSWiFi](https://github.com/blocksds/dswifi) (MIT, with lwIP: BSD, and Mbed TLS:
Apache 2.0). The font is the 6×8 one from the BlocksDS SDK examples (CC0,
`tools/font_6x8.LICENSE.txt`). Portraits are from PMD SpriteCollab (CC BY-NC 4.0).
Pokédex data: the Boundless Black 2 documentation by the hack's author, read by the
Mac for your own use and not redistributed.
Code: CC BY-NC-SA 4.0, like the rest of TamaPoke.
