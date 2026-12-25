# TamaPoke for Apple Watch

A watchOS build of TamaPoke. It runs **the same game logic as the board**
(`../pet.cpp`, compiled unchanged) with a SwiftUI interface, and raises **every
Pokémon that has a sprite in [PMD SpriteCollab](https://sprites.pmdcollab.org/)**:
964 species across all nine generations (shinies included), not just the 151.

Runs on its own on the watch (watchOS 10 or later). There's also an **iPhone app**
(iOS 17 or later) that plays the same game with more room, and has a dressing room:
see [iPhone app](#iphone-app).

## Install on your watch

1. **Xcode > Settings > Components**: install the **watchOS** platform. Xcode needs
   it for any watchOS build, including one for a real watch. Without it you get
   "watchOS … is not installed" or "No available simulator runtimes for platform
   watchsimulator".
2. Download the bundled sprites (they aren't in the repo, see `CREDITS.md`):
   `python3 tools/fetch_watch_sprites.py`. Then open `watch/TamaPokeWatch.xcodeproj`.
3. Signing: create `watch/Signing.xcconfig` (gitignored) with
   `TAMAPOKE_TEAM = <your Team ID>`, `TAMAPOKE_BUNDLE_ID = <something unique>`
   (e.g. `com.yourname.tamapoke.watch`) and `TAMAPOKE_PHONE_BUNDLE_ID` for the
   iPhone app: the watch ID without its last part (`com.yourname.tamapoke`).
   Or pick your team in *Signing & Capabilities*. A free Apple ID works: the app
   then has to be reinstalled every 7 days.
4. Turn on **Developer Mode** on the watch (Settings > Privacy & Security), with
   the watch paired to an iPhone that's connected to the Mac.
5. Pick your watch as the run destination and press Run.

## Playing

Swipe up and down (or turn the Digital Crown) between five pages:

- **Home**: the habitat (biome of the species, lit by the real time of day). Tap to
  pet it (or crack the egg), hold for 1 s to release it. Evolve, farewell and run-away
  prompts show up here, and nothing happens without your OK, the same as on the board.
- **Team**: raise up to **6 at once**. Swipe left and right on the home screen
  to move between them; the one you stop on is the one you look after. Past the
  last one is the team card, where "New egg" adds another (after your first
  partner hatches). The others
  keep living in the background, so each needs its own care. The Pokédex, the
  daily streak, total medals and minigame records are shared by the whole team;
  needs, level, bond and medals belong to each pet.
- **Complication**: add TamaPoke to a watch face (touch and hold the face →
  Edit → Complications). It shows the pet you have selected, awake or asleep, in
  round, corner, rectangular and inline slots. The app updates it whenever that
  changes, so it's always right about sleep. The level it shows catches up the
  next time you open the app. Awake, it plays its idle animation slowly for 15
  minutes after you've used the app, then rests on a still frame (an all-day
  animation on the watch face drains the battery).
- **PC** (with [TamaPoke Link](../link/README.md) on your Mac): trade
  Pokémon with a Pokémon Boundless Black 2 save. **Sync with PC** on the team card brings in the
  ones you sent from the page, and **Status → Send to PC** sends one back.
  A pet that says **farewell** goes there too: its goodbye plays, a blessed egg
  takes its place, and the pet waits in the Mac's inbox for a box in the save.
  If the Mac can't be reached, the app keeps it until the next sync.
- **Care**: feeding (drag a berry to it: Cheri, Oran, Lum, Pecha or Sitrus; each species secretly loves one), candy, play, training, bath, sleep, pet.
- **Bath**: scrub your Pokémon with your finger. Suds foam up and the dirt fades;
  once it's clean, water rinses it and it sparkles. The dirtier, the longer the scrub.
  It gets dirty little by little as hygiene drops (mud splotches, then stink lines),
  instead of the board's poop icons.
- **Pet**: stroke your Pokémon with your finger. It wiggles and the watch purrs; each
  full stroke is a caress (happiness and bond) with a burst of hearts. Five fill
  the hearts and it's overjoyed.
- **Play** is fetch (trains SPEED): flick up to throw the ball, harder to throw
  farther, sideways to aim. Your Pokémon runs after it; if it gets there before
  the ball lands it catches it, worth up to 5 points the farther the throw, else
  it fetches it after the bounce for 1. Faster Pokémon catch longer throws. 5 throws.
- **Training** is a wild battle (trains STRENGTH): a random Pokémon appears, mostly
  from your Pokémon's habitat. Both use their species' real moves (the last four
  damaging ones learned by their level). Tap to attack with one; the gauge fills
  for your strongest, shown by its type's symbol, with effects in type (flames,
  bolts, droplets…). Swipe to dodge when the opponent warns with its move's type.
  Stats, the type chart and same-type bonus decide the damage; winning trains more.
- **Status**: needs, battle stats, bond, your walk, streak, medals, nickname, sprite downloads.
- **Walks**: your steps raise the Pokémon on screen. The first time the app opens
  it asks to read your **step count from Apple Health** (read only; it never writes).
  Each time it opens, every 1,000 steps that day gives **10 XP** (a level is 60),
  +3 joy and +1 bond, and every 4,000 it finds a berry on the way and eats it. Up to
  20,000 steps a day count, and yesterday's last steps are given the next morning.
  The same steps never give twice: what each day gave is kept by date and shared
  between the watch and the iPhone, and turning the clock back gives nothing. An
  egg keeps your steps until it hatches. **Status → Walk** shows today's steps, the
  next reward, what they gave and the week's total; without Health access, the
  card says how to turn it on (Settings → Privacy & Security → Health → TamaPoke).
- **Pokédex**: all 964, by generation. Raised species show their sprite; tap one
  for its animation, base stats and evolutions.

The rules are the board's (see the game manual in the main README). The watch
differs in three places:

- **Time away.** The app only runs while it's on screen. When you come back, the
  time away is applied with the board's "switched off" rules: the needs drop
  gently with a floor, and there are no slip-ups or running away while you're
  gone. Short gaps (under 2 minutes) count as normal play time.
- **Reminders.** A notification taps your wrist when it's getting hungry, needs a
  bath, or the egg hatches.
- **Sound.** The board's sound effects play as haptics.

## Sprites

Sprites are downloaded from SpriteCollab the first time a species is needed, and
then cached. The egg's species and the next evolutions download in advance, so
hatching and evolving work offline. Only the 7 sheets the game animates are
fetched (about 60–80 KB a species). Bulbasaur, Charmander, Squirtle, Pikachu,
Pichu and Eevee (plus their shinies) ship inside the app, so the first run works
without a connection. Downloaded sprites can be cleared on the Status page.

## iPhone app

The `TamaPokePhone` scheme builds the iPhone app with the watch app inside it:
run it on the iPhone and the watch app installs from it too (or keep installing
the watch app on its own, as above).

- **One game on both.** The first time it opens, the iPhone app waits for your
  watch's game (open TamaPoke on the watch) and takes it over. After that, whatever
  you do on either one goes to the other (WatchConnectivity). The two games are
  merged one Pokémon at a time: each keeps the care it got last, on whichever
  device, so playing on both while they can't reach each other loses nothing. A
  Pokémon that left (a farewell, Send to PC, a release) stays gone on both and
  goes to the PC only once. Without a watch, "Start a new game on this iPhone" plays on the phone alone.
- **Everything from the watch:** Home with all care actions and minigames, the
  Park, the Pokédex, team, stats, medals and syncing with TamaPoke Link.
- **Dress Up:** a dressing room with 25 accessories (hats, glasses, bows, held
  items, balloons…). Tap one to put it where it goes, or drag it onto your Pokémon.
  Drag to move, pinch and twist to size and turn it, flip it, put it behind, take it
  off by dragging it away; undo. **OK!** keeps the outfit. Each Pokémon has its own,
  and it's worn on the home screen and in the Park, on the watch too.
- **Trade face to face** (Team → Trade with a friend nearby): swap Pokémon with
  another iPhone running TamaPoke, over Wi-Fi or Bluetooth with no Mac or internet
  (MultipeerConnectivity; iOS asks once to find devices on the local network).
  Each phone lists the trainers nearby; tap one, they accept, and you both pick a
  Pokémon from your team. The swap happens only once **both** have confirmed the
  pair on screen, and changing either offer clears both confirmations. The whole
  Pokémon travels: species, shiny, level, genes, training, needs, bond, nickname
  and outfit, and it fills your Pokédex. Your Pokédex, streak and records stay
  yours. Eggs and Pokémon from your game save can't be traded. Your watch follows
  at its next sync: the Pokémon you gave leaves it and the new one arrives.
  If the connection drops mid-trade, nobody loses a Pokémon: before the last
  step nothing has moved; in the split second of the swap itself, the phone that
  started it keeps its Pokémon locked until the two phones meet in Trade again,
  and then finishes or undoes the trade. The rules are in `Phone/Trade/TradeProtocol.swift`,
  and `tools/test_trade.sh` cuts the connection after every message of a trade
  and checks that each Pokémon ends up in exactly one place.

The reminders and the automatic PC sync stay on the watch.

## How it's built

| Path | What |
|---|---|
| `../pet.cpp`, `../pet.h` | the board's game logic, shared with the firmware |
| `Engine/dex_national.h` | the national Pokédex table, generated by `../tools/gen_dex_national.py` |
| `Engine/TamaEngine.{h,cpp}` | plain C API that Swift calls; Arduino shim (clock, random) |
| `Engine/shim/Preferences.mm` | the ESP32 `Preferences` (NVS) API on NSUserDefaults |
| `App/Sprites/` | AnimData.xml + sheet decoding, download/cache, thumbnails |
| `App/Game/` | game loop, haptics, reminders, Pokédex helpers |
| `App/Views/` | SwiftUI screens and minigames |
| `App/Game/PairSync.swift` | the game handed between iPhone and watch |
| `App/Game/Wardrobe.swift`, `AccessoryCatalog.swift` | outfits and the accessories' pixel art |
| `App/Game/Berry.swift`, `App/Views/FeedView.swift` | the food and the feeding scene |
| `Phone/` | the iPhone app: tabs, team, the dressing room |
| `Resources/Sprites/` | bundled starter sprites (`../tools/fetch_watch_sprites.py`) |
| `App/Game/Moves.swift`, `App/Views/MoveFX.swift` | battle moves (each species' own, by level) and their effects in type |
| `Resources/Moves/moves.json` | every species' types and damaging level-up moves (`../tools/gen_moves.py`, from PokeAPI's data) |
| `Resources/Items/` | the berries' Gen 3 bag sprites (from the pokeemerald decompilation, palettes applied) |
| `Resources/Scenes/` | pixel-art habitats, 6 biomes × day/dusk/night + drifting clouds (`../tools/make_watch_scenes.py`) |
| `Resources/Assets.xcassets/AppIcon.appiconset/` | the pixel-art app icon (`../tools/make_watch_icon.py`) |

The firmware build doesn't change. `../dexsel.h` picks `dex.h` (151) unless the
compiler gets `-DTAMAPOKE_NATIONAL_DEX=1`, which only the watch project passes.
Likewise the boards have 3 berries; the watch project passes `-DTP_BERRY_KINDS=5`.

Regenerate:

```bash
python3 tools/gen_dex_national.py     # national dex (downloads PokeAPI CSVs + SpriteCollab tracker)
python3 tools/fetch_watch_sprites.py  # bundled starter sprites
python3 tools/make_watch_icon.py      # app icon
python3 tools/make_watch_scenes.py    # habitat backgrounds (--preview sheet.png for a contact sheet)
cd watch && xcodegen generate         # project from project.yml (optional: the .xcodeproj is checked in)
make -C test                          # board tests + national-dex tests
```

## National dex rules

- Gen 1 keeps the board's hand-tuned levels, rarities and biomes.
- Later generations take evolution levels from PokeAPI. Stone, friendship and
  similar evolutions become level 30, trades level 40, and babies evolve at 12.
- Branching evolutions (Eevee's eight, Tyrogue, Kirlia, Wurmple…) favour the
  branch you haven't raised yet.
- Rarity: legendary, mythical, Ultra Beasts and Paradox Pokémon are legendary;
  a capture rate of 45 or less is rare; starters stay common.
- Evolutions that need a regional form (Sirfetch'd, Perrserker…) are left out,
  since only default forms are drawn. Those species hatch from eggs instead.
- The 61 species SpriteCollab has no sprite for yet are skipped.

## License

Same as TamaPoke: code CC BY-NC-SA 4.0. Sprites by the PMD SpriteCollab
contributors, CC BY-NC 4.0; Pokémon © Nintendo / Game Freak. Personal,
non-commercial use only: don't publish it on the App Store.
