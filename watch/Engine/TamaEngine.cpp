#include "TamaEngine.h"

#include <Arduino.h>
#include <stdarg.h>
#include <time.h>
#include <os/log.h>

#include "pet.h"
#include "audio.h"

// ---- Arduino shim -------------------------------------------------------------

static uint64_t gActiveNs = 0;     // on-screen time already accumulated
static uint64_t gActiveSince = 0;  // when the current on-screen stretch began
static bool gActive = false;

static uint64_t nowNs() { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW); }

uint32_t millis() {
  uint64_t ns = gActiveNs + (gActive ? nowNs() - gActiveSince : 0);
  return (uint32_t)(ns / 1000000ULL);
}

// time the app was away but that is too short for Pet::syncClock (< 2 min):
// it is added to millis() so Pet::update runs it as ordinary live minutes
static void tpClockAdvance(uint64_t ms) { gActiveNs += ms * 1000000ULL; }

void tpClockSetActive(bool active) {
  if (active == gActive) return;
  if (active) {
    gActiveSince = nowNs();
  } else {
    gActiveNs += nowNs() - gActiveSince;
  }
  gActive = active;
}

long random(long howbig) {
  if (howbig <= 0) return 0;
  return (long)arc4random_uniform((uint32_t)howbig);
}
long random(long howsmall, long howbig) {
  if (howsmall >= howbig) return howsmall;
  return howsmall + random(howbig - howsmall);
}
void randomSeed(unsigned long) {}

WatchSerial Serial;
int WatchSerial::printf(const char *fmt, ...) {
#if DEBUG
  char buf[256];
  va_list ap;
  va_start(ap, fmt);
  int n = vsnprintf(buf, sizeof buf, fmt, ap);
  va_end(ap);
  os_log(OS_LOG_DEFAULT, "%{public}s", buf);
  return n;
#else
  return 0;
#endif
}
void WatchSerial::print(const char *s) { printf("%s", s); }
void WatchSerial::println(const char *s) { printf("%s\n", s); }

// ---- sound -> haptics (Swift installs the handler) ---------------------------

static void (*gSfx)(uint8_t) = nullptr;
static int gCurrent = -1;  // slot whose code is running (-1: none)
static int gActiveSlot = 0;    // slot on screen
void sfxPlay(uint8_t id) {
  // only the pet you're looking at makes noise (the others still level up quietly)
  if (gSfx && (gCurrent < 0 || gCurrent == gActiveSlot)) gSfx(id);
}
void tp_set_sfx_handler(void (*handler)(uint8_t)) { gSfx = handler; }

// ---- the team: up to TP_MAX_SLOTS pets, each the board's Pet ------------------
//
// Each pet is saved in its own Preferences namespace ("tamapoke" for the first,
// so a save from the one-pet version carries over, then "tamapoke1".."5").
// What belongs to the player rather than to one creature (the Pokedex, the daily
// streak, total medals and minigame records) lives here once and is handed to
// whichever pet is running, then read back from it.

static Pet gPets[TP_MAX_SLOTS];
static int gSlots = 1;
static Preferences gTeamPrefs;

struct PlayerState {
  uint8_t dexReg[(DEX_COUNT + 7) / 8];
  uint8_t dexShinyReg[(DEX_COUNT + 7) / 8];
  uint16_t streak, bestStreak, totalMedals, lastMilestone, gameHi, strHi;
  uint32_t lastCareDay;
};
static PlayerState gPlayer;

static void playerInto(Pet &p) {
  memcpy(p.dexReg, gPlayer.dexReg, sizeof p.dexReg);
  memcpy(p.dexShinyReg, gPlayer.dexShinyReg, sizeof p.dexShinyReg);
  p.streak = gPlayer.streak;
  p.bestStreak = gPlayer.bestStreak;
  p.totalMedals = gPlayer.totalMedals;
  p.lastMilestone = gPlayer.lastMilestone;
  p.gameHi = gPlayer.gameHi;
  p.strHi = gPlayer.strHi;
  p.lastCareDay = gPlayer.lastCareDay;
}

static void playerFrom(const Pet &p) {
  memcpy(gPlayer.dexReg, p.dexReg, sizeof gPlayer.dexReg);
  memcpy(gPlayer.dexShinyReg, p.dexShinyReg, sizeof gPlayer.dexShinyReg);
  gPlayer.streak = p.streak;
  gPlayer.bestStreak = p.bestStreak;
  gPlayer.totalMedals = p.totalMedals;
  gPlayer.lastMilestone = p.lastMilestone;
  gPlayer.gameHi = p.gameHi;
  gPlayer.strHi = p.strHi;
  gPlayer.lastCareDay = p.lastCareDay;
}

// Each save holds the player state as it was when that pet last saved: merge
// them, newest streak wins, everything else accumulates.
static void playerMerge(const Pet &p, bool first) {
  if (first) {
    playerFrom(p);
    return;
  }
  for (size_t i = 0; i < sizeof gPlayer.dexReg; i++) {
    gPlayer.dexReg[i] |= p.dexReg[i];
    gPlayer.dexShinyReg[i] |= p.dexShinyReg[i];
  }
  if (p.lastCareDay > gPlayer.lastCareDay) {
    gPlayer.lastCareDay = p.lastCareDay;
    gPlayer.streak = p.streak;
    gPlayer.lastMilestone = p.lastMilestone;
  }
  gPlayer.bestStreak = max(gPlayer.bestStreak, p.bestStreak);
  gPlayer.totalMedals = max(gPlayer.totalMedals, p.totalMedals);
  gPlayer.gameHi = max(gPlayer.gameHi, p.gameHi);
  gPlayer.strHi = max(gPlayer.strHi, p.strHi);
}

template <class F> static auto withPet(int i, F fn) {
  Pet &p = gPets[i];
  playerInto(p);
  gCurrent = i;
  struct Done {
    Pet &p;
    ~Done() { playerFrom(p); gCurrent = -1; }
  } done{p};
  return fn(p);
}

static bool playerHas(const uint8_t *bits, int16_t d) {
  return d >= 1 && d <= DEX_COUNT && (bits[(d - 1) >> 3] & (1 << ((d - 1) & 7)));
}
static uint16_t playerRegistered() {
  uint16_t n = 0;
  for (int16_t d = 1; d <= DEX_COUNT; d++) n += playerHas(gPlayer.dexReg, d);
  return n;
}

static void slotNamespace(int i, char *out, size_t n) {
  if (i == 0) snprintf(out, n, "tamapoke");
  else snprintf(out, n, "tamapoke%d", i);
}

// Mirror of the pets' clock anchor (set in begin() and every syncClock()).
static uint32_t gAnchorEpoch = 0, gAnchorMs = 0;

void tp_begin(void) {
  gTeamPrefs.begin("tamapoke_team", false);
  gSlots = gTeamPrefs.getUChar("slots", 1);
  if (gSlots < 1 || gSlots > TP_MAX_SLOTS) gSlots = 1;
  gActiveSlot = gTeamPrefs.getUChar("active", 0);
  if (gActiveSlot >= gSlots) gActiveSlot = 0;
  char ns[16];
  for (int i = 0; i < gSlots; i++) {
    slotNamespace(i, ns, sizeof ns);
    gPets[i].begin(ns);
    playerMerge(gPets[i], i == 0);
  }
  gAnchorEpoch = gPets[0].savedEpoch();
  gAnchorMs = millis();
}

void tp_set_active(bool active) { tpClockSetActive(active); }

void tp_update(void) {
  uint32_t now = millis();
  for (int i = 0; i < gSlots; i++) withPet(i, [&](Pet &p) { p.update(now); });
}

// Pet::syncClock() ignores gaps under 2 minutes (it was written for the board
// booting) and then moves its anchor, so those minutes would be lost. A watch
// app is put away and raised again all day: run short gaps as live time instead.
// Longer gaps take the board's offline path (gentle drain, no slip-ups).
void tp_sync_clock(uint32_t now) {
  uint32_t live = millis() - gAnchorMs;
  if (gAnchorEpoch && clockOfflineMinutes(gAnchorEpoch, now, live) < 2) {
    uint64_t expectedMs = (uint64_t)gAnchorEpoch * 1000 + live;
    uint64_t nowMs = (uint64_t)now * 1000;
    if (nowMs > expectedMs + 1000) {
      tpClockAdvance(nowMs - expectedMs);
      tp_update();
    }
  }
  for (int i = 0; i < gSlots; i++) withPet(i, [&](Pet &p) { p.syncClock(now); });
  gAnchorEpoch = now;
  gAnchorMs = millis();
}

void tp_flush_save(void) {
  for (int i = 0; i < gSlots; i++) withPet(i, [](Pet &p) { p.flushSave(); });
}

int tp_slot_count(void) { return gSlots; }
int tp_active_slot(void) { return gActiveSlot; }

void tp_set_active_slot(int slot) {
  if (slot < 0 || slot >= gSlots || slot == gActiveSlot) return;
  gActiveSlot = slot;
  gTeamPrefs.putUChar("active", (uint8_t)gActiveSlot);
}

int tp_add_slot(uint32_t unixTime) {
  if (gSlots >= TP_MAX_SLOTS) return -1;
  if (playerRegistered() == 0) return -1;  // pick and hatch the first partner first
  int i = gSlots;
  char ns[16];
  slotNamespace(i, ns, sizeof ns);
  Preferences old;  // a namespace left by an earlier, removed pet
  old.begin(ns, false);
  old.clear();
  gPets[i] = Pet();
  gPets[i].begin(ns);  // a fresh save: lays an egg (and would ask for a starter)
  withPet(i, [&](Pet &p) {
    p.newEgg();  // again, now with the player's Pokedex: a normal egg roll
    p.syncClock(unixTime);
  });
  gSlots = i + 1;
  gTeamPrefs.putUChar("slots", (uint8_t)gSlots);
  tp_set_active_slot(i);
  return i;
}

static void beginSlot(int i) {
  char ns[16];
  slotNamespace(i, ns, sizeof ns);
  gPets[i] = Pet();
  gPets[i].begin(ns);
}

int tp_add_visitor(int16_t dex, uint16_t level, bool shiny, const char *nick, uint32_t unixTime) {
  if (gSlots >= TP_MAX_SLOTS || dex < 1 || dex > DEX_COUNT) return -1;
  int i = gSlots;
  char ns[16];
  slotNamespace(i, ns, sizeof ns);
  Preferences old;
  old.begin(ns, false);
  old.clear();
  beginSlot(i);
  withPet(i, [&](Pet &p) {
    p.adoptVisitor(dex, level, shiny, nick ? nick : "");
    p.syncClock(unixTime);
  });
  gSlots = i + 1;
  gTeamPrefs.putUChar("slots", (uint8_t)gSlots);
  gActiveSlot = -1;  // force the write
  tp_set_active_slot(i);
  return i;
}

int tp_add_traded(uint32_t unixTime) {
  if (gSlots >= TP_MAX_SLOTS) return -1;
  int i = gSlots;
  beginSlot(i);
  if (!withPet(i, [&](Pet &p) { return p.arriveByTrade(unixTime); })) {
    char ns[16];
    slotNamespace(i, ns, sizeof ns);
    Preferences pr;
    pr.begin(ns, false);
    pr.clear();
    gPets[i] = Pet();
    return -1;
  }
  gSlots = i + 1;
  gTeamPrefs.putUChar("slots", (uint8_t)gSlots);
  gActiveSlot = -1;  // force the write
  tp_set_active_slot(i);
  return i;
}

void tp_remove_slot(int slot, uint32_t unixTime) {
  if (slot < 0 || slot >= gSlots) return;
  char ns[16];
  slotNamespace(slot, ns, sizeof ns);
  if (gSlots == 1) {  // never an empty team: start over with an egg
    Preferences pr;
    pr.begin(ns, false);
    pr.remove("extra");
    withPet(0, [](Pet &p) { p.newEgg(); });
    return;
  }
  for (int j = slot; j < gSlots - 1; j++) {
    char a[16], b[16];
    slotNamespace(j + 1, a, sizeof a);
    slotNamespace(j, b, sizeof b);
    Preferences::moveNamespace(a, b);
  }
  gSlots--;
  for (int j = slot; j < gSlots; j++) {
    beginSlot(j);
    withPet(j, [&](Pet &p) { p.syncClock(unixTime); });
  }
  gPets[gSlots] = Pet();
  gTeamPrefs.putUChar("slots", (uint8_t)gSlots);
  int active = gActiveSlot > slot ? gActiveSlot - 1 : (gActiveSlot == slot ? (slot < gSlots ? slot : gSlots - 1) : gActiveSlot);
  gActiveSlot = -1;
  tp_set_active_slot(active);
}

void tp_slot_set_extra(int slot, const char *utf8) {
  if (slot < 0 || slot >= gSlots) return;
  char ns[16];
  slotNamespace(slot, ns, sizeof ns);
  Preferences pr;
  pr.begin(ns, false);
  if (utf8 && *utf8) pr.putBytes("extra", utf8, strlen(utf8));
  else pr.remove("extra");
}

size_t tp_slot_extra(int slot, char *buf, size_t cap) {
  if (cap) buf[0] = 0;
  if (slot < 0 || slot >= gSlots) return 0;
  char ns[16];
  slotNamespace(slot, ns, sizeof ns);
  Preferences pr;
  pr.begin(ns, true);
  size_t n = pr.getBytesLength("extra");
  if (cap > 1 && n) {
    size_t got = pr.getBytes("extra", buf, cap - 1);
    buf[got] = 0;
  }
  return n;
}

static void fillState(const Pet &p, TPState *s) {
  *s = TPState{};
  s->species = p.speciesId;
  s->prevSpecies = p.prevSpeciesId;
  s->shiny = p.shiny;
  s->isEgg = p.isEgg();
  s->eggCracks = p.eggCracks();
  s->eggRarity = p.eggRarity();
  s->eggSpecies = p.eggSpecies();
  s->eggShiny = p.eggWillBeShiny();
  s->fullness = p.fullness;
  s->joy = p.joy;
  s->energy = p.energy;
  s->hygiene = p.hygiene;
  s->poops = p.poops;
  s->weight = p.weight;
  s->level = p.level();
  s->ageMinutes = p.ageMinutes;
  s->careMistakes = p.careMistakes;
  s->sleeping = p.sleeping;
  s->eating = p.eating();
  s->heart = p.showHeart();
  s->evolving = p.evolving();
  s->evolveT = p.evolveT();
  s->ceremony = p.ceremony;
  s->ceremonyT = p.ceremonyT();
  s->mood = p.mood();
  s->wantEvolve = p.wantEvolveButton();
  s->wantFarewell = p.wantFarewellButton();
  s->canRunaway = p.canRunawayNow();
  s->awaitingStarter = p.awaitingStarter();
  s->atk = p.atkStat();
  s->def = p.defStat();
  s->spe = p.speStat();
  s->trAtk = p.trAtk;
  s->trDef = p.trDef;
  s->trSpe = p.trSpe;
  s->bond = p.bond;
  s->streak = gPlayer.streak;
  s->bestStreak = gPlayer.bestStreak;
  s->medals = p.medals;
  s->totalMedals = gPlayer.totalMedals;
  s->newMedal = p.newMedal;
  s->showMedal = p.showMedal();
  s->showMilestone = p.showMilestone();
  s->milestone = gPlayer.lastMilestone;
  s->berryKnown = p.berryKnown;
  s->favoriteBerry = p.isEgg() ? 0 : (uint8_t)(p.speciesId % TP_BERRY_KINDS);
  s->gameHi = gPlayer.gameHi;
  s->strHi = gPlayer.strHi;
  s->registered = playerRegistered();  // the shared Pokedex, not this pet's copy
  s->visitor = p.visitor;
  s->genes[0] = p.geneAtk;
  s->genes[1] = p.geneDef;
  s->genes[2] = p.geneSpe;
  memcpy(s->nick, p.nick, sizeof s->nick);
  s->nick[sizeof s->nick - 1] = 0;
}

void tp_get_state(TPState *s) { fillState(gPets[gActiveSlot], s); }

void tp_get_slot_state(int slot, TPState *s) {
  if (slot < 0 || slot >= gSlots) slot = gActiveSlot;
  fillState(gPets[slot], s);
}

// care and decisions act on the pet on screen
#define ACTIVE(body) withPet(gActiveSlot, [&](Pet &p) { body; })

void tp_feed_berry(uint8_t color) { if (color < TP_BERRY_KINDS) ACTIVE(p.feedBerry(color)); }
void tp_feed_candy(void) { ACTIVE(p.feedCandy()); }
void tp_play_result(uint16_t score) { ACTIVE(p.playResult(score)); }
uint8_t tp_train_strength(uint16_t hits) { return withPet(gActiveSlot, [&](Pet &p) { return p.trainStrength(hits); }); }
void tp_toggle_sleep(void) { ACTIVE(p.toggleLight()); }
void tp_clean(void) { ACTIVE(p.clean()); }
void tp_caress(void) { ACTIVE(p.caress()); }
void tp_park_treat(int32_t slot, int8_t berry) {
  if (slot < 0 || slot >= gSlots) return;
  if (berry >= TP_BERRY_KINDS) return;
  withPet(slot, [&](Pet &p) {
    if (berry >= 0) p.feedBerry((uint8_t)berry);
    else p.caress();
  });
}
uint16_t tp_walk(uint8_t thousands) {
  int i = gActiveSlot;
  if (i < 0 || i >= gSlots) return 0;
  return withPet(i, [&](Pet &p) { return p.walk(thousands); });
}
void tp_walk_berry(uint8_t color) {
  if (color < TP_BERRY_KINDS) ACTIVE(p.walkBerry(color));
}
void tp_egg_tap(void) { ACTIVE(p.eggTap()); }
void tp_choose_starter(int16_t dex) {
  if (dex >= 1 && dex <= DEX_COUNT && (DEX_TBL[dex].sprite & DEX_HAS_SPRITE)) ACTIVE(p.chooseStarter(dex));
}
void tp_rename(const char *utf8) { ACTIVE(p.rename(utf8 ? utf8 : "")); }

void tp_evolve(void) { ACTIVE(p.evolve()); }
void tp_decline_evolve(void) { ACTIVE(p.declineEvolve()); }
void tp_farewell(void) { ACTIVE(if (p.canFarewellNow()) p.startFarewell()); }
void tp_decline_farewell(void) { ACTIVE(p.declineFarewell()); }
void tp_runaway(void) { ACTIVE(if (p.canRunawayNow()) p.startRunaway()); }
void tp_release(void) { ACTIVE(p.release()); }

// ---- Pokedex ---------------------------------------------------------------------

static bool valid(int16_t d) { return d >= 1 && d <= DEX_COUNT; }

int16_t tp_dex_count(void) { return DEX_COUNT; }
int16_t tp_dex_obtainable(void) { return DEX_OBTAINABLE; }
const char *tp_dex_name(int16_t dex) { return dexName(dex); }
bool tp_dex_registered(int16_t dex) { return playerHas(gPlayer.dexReg, dex); }
bool tp_dex_shiny_registered(int16_t dex) { return playerHas(gPlayer.dexShinyReg, dex); }
uint16_t tp_dex_accent(int16_t dex) { return DEX_TBL[valid(dex) ? dex : 0].accent; }
uint8_t tp_dex_biome(int16_t dex) { return valid(dex) ? DEX_TBL[dex].biome : 0; }
uint8_t tp_dex_gen(int16_t dex) { return valid(dex) ? DEX_TBL[dex].gen : 0; }
uint8_t tp_dex_sprite_flags(int16_t dex) { return valid(dex) ? DEX_TBL[dex].sprite : 0; }
uint8_t tp_dex_rarity(int16_t dex) { return valid(dex) ? DEX_TBL[dex].rarity : 0; }

void tp_dex_base_stats(int16_t dex, uint8_t *hp, uint8_t *atk, uint8_t *def, uint8_t *spe) {
  const DexEntry &e = DEX_TBL[valid(dex) ? dex : 0];
  *hp = e.bHp;
  *atk = e.bAtk;
  *def = e.bDef;
  *spe = e.bSpe;
}

int tp_dex_evolutions(int16_t dex, int16_t *out, int max) {
  if (!valid(dex) || max <= 0) return 0;
  int n = 0;
  for (int i = 0; i < NUM_DEX_BRANCHES && n < max; i++)
    if (DEX_BRANCHES[i].from == dex) out[n++] = DEX_BRANCHES[i].to;
  if (n == 0 && DEX_TBL[dex].evolvesTo) out[n++] = (int16_t)DEX_TBL[dex].evolvesTo;
  return n;
}
