# TamaPoke Link

Move Pokémon between a **Pokémon Boundless Black 2** save and the TamaPoke Apple
Watch app, from a page on your Mac.

```
python3 link/server.py
```

That opens <http://localhost:8642>. Plug in the DSi's SD card first: the page finds
`roms/nds/saves/…Boundless….sav` and the ROM next to it (`roms/nds/…Boundless….nds`)
by itself. The ROM is read once, for the game's own tables (species, base stats,
growth rates, abilities, learnsets, names); after that a cached copy is enough.

## Save → watch

Pick a Pokémon in your party or boxes and choose **Send to watch**. It leaves
the save right away (after a backup) and waits on the page until the watch
syncs: swipe left past your last Pokémon on the home screen (the team card checks the PC) or tap **Sync with PC** there. The watch doesn't poll, to save its battery: it also syncs when TamaPoke starts and when its team changes.
It joins the team if there's room (6 at most); otherwise it waits.

On the watch it keeps its level, nature, IVs, EVs, ability, item, moves and
trainer, and the Status page shows its real stats. It lives like any other pet,
with these differences:

- It never leaves by itself (no farewell or running away).
- It isn't released. **Send to PC** returns it to your save instead.
- It levels up at the watch's pace, one level per hour while it's on the watch, up to 100.
- It can evolve when the watch offers to.

## Watch → save

On the watch: **Status → Send to PC**. On the page you can also tap a watch
Pokémon and choose **Bring to PC**, and it leaves at the watch's next sync. It
appears under **Back from the watch**; **Put in box** writes it to the first
free box slot, and **Remove** drops it without writing it (a copy you don't
want). The same Pokémon sent from both the watch and the iPhone is taken once.

- **A Pokémon from your save goes home as itself**, with the levels and
  evolutions it gained on the watch. Its EXP is set to its new level, and its
  ability follows the evolution. Everything else is byte for byte what it left
  with, plus the nickname if you renamed it on the watch.
- **A Pokémon raised on the watch** becomes a new Pokémon of yours (you as
  trainer, met in a link trade):
  - It keeps its level, shininess and nickname.
  - Its moves are the latest it would know at that level.
  - Its Attack, Defense and Speed IVs come from its watch genes; the other
    IVs and its nature are random.
  - Its friendship includes its bond.

## On the DSi

[TamaPoke Link for DSi](../ds/README.md) does the same from the DSi, over Wi-Fi,
with the SD card left in the DSi: pick the save, then send, bring back and put
away Pokémon from its two screens. The Mac still runs this server, and the DSi
talks to it. The DSi also has a Pokédex (where to find each Pokémon, on a map,
and how it evolves): the server reads it from the hack's official docs, which
`link/dex.py` downloads at most once a week into the data folder, and draws the
maps with `link/dexmap.py`.

The server keeps a copy of the save each time the DSi opens it or makes a trade
(`ds-save.sav` in the data folder). With no SD card in, the page shows that last
copy, to look at only, so your boxes stay visible with the DSi off.

```
ds/build.sh                          # build the DSi app (Docker)
python3 link/server.py --ds-setup    # with the DSi's SD card in the Mac: app + settings onto the card
```

The page shows when the DSi last connected. A change the DSi is in the middle of
writing is held until it finishes: the watch doesn't get that Pokémon, and the
page can't move it.

## Safety

- **Backups:** every write first copies the save to
  `~/Library/Application Support/TamaPoke Link/backups/` (the last 60 are kept).
  The new file is checked after it's written.
- **Writes:** only happen when you click something on the page. Watch syncs never
  touch the save.
- **Validation:** the save is checked before anything is changed, and a file
  that doesn't match is refused. The checks cover the block checksums, the
  game's two copies of the data, and Boundless's anti-tamper seal (a SHA-256 of
  the data kept in its own save area). Every write updates both copies and the
  seal, or the game reports the save as corrupted.
- **Access:** only this Mac can use the page. The watch's calls need a secret token
  that's built into the watch app, and the DSi's need its own token, from
  `tamapoke/link.ini` on its card.
- **Where it works:** use the page while the SD card is in the Mac, and put the card
  back in the DSi before you play.

## Connecting the watch

The watch app needs your Mac's address and the token. Write them once, then
rebuild the watch app:

```
python3 link/server.py --watch-config   # writes watch/Link.xcconfig (not committed)
```

The watch has to be on the same Wi-Fi as the Mac, or connected through an iPhone
on that Wi-Fi.

## Limits

- **Species:** only those with a watch sprite can go to the watch, which is 964
  of the 1025. The page says so for the others. Eggs stay in the game.
- **Abilities:** the hack numbers some abilities above 255, and the save record
  stores the ability in one byte. When an evolution would need one of those, the
  link picks the species' other regular ability instead.
- **Moves:** learning new moves happens in the game (Move Reminder), not on the
  watch.
- **Extra boxes:** the hack's 16 extra boxes (25 to 40) aren't shown or used.
