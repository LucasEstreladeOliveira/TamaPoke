#include "battle.h"
#include <math.h>
#include <string.h>
#include "dexsel.h"
#include "battle_moves.h"

// Ported from the watch app: MoveBook and TypeChart (watch/App/Game/Moves.swift,
// TypeChart.swift) and Battle (watch/App/Views/BattleView.swift). Keep the
// numbers in step with those: test/test_battle.cpp checks them against values
// taken from the watch's code.

bool BMove::operator==(const BMove &o) const {
  return type == o.type && power == o.power && special == o.special && strcmp(name, o.name) == 0;
}

static const char *const TYPE_NAMES[TY_COUNT] = {
  "Normal", "Fire", "Water", "Electric", "Grass", "Ice", "Fighting", "Poison", "Ground",
  "Flying", "Psychic", "Bug", "Rock", "Ghost", "Dragon", "Dark", "Steel", "Fairy",
};

const char *battleTypeName(uint8_t t) { return t < TY_COUNT ? TYPE_NAMES[t] : "?"; }

#define RGB565(v) ((uint16_t)((((v) >> 19) & 0x1F) << 11 | (((v) >> 10) & 0x3F) << 5 | (((v) >> 3) & 0x1F)))
static const uint16_t TYPE_COLOURS[TY_COUNT] = {
  RGB565(0xA8A77A), RGB565(0xEE8130), RGB565(0x6390F0), RGB565(0xF7D02C), RGB565(0x7AC74C), RGB565(0x96D9D6),
  RGB565(0xC22E28), RGB565(0xA33EA1), RGB565(0xE2BF65), RGB565(0xA98FF3), RGB565(0xF95587), RGB565(0xA6B91A),
  RGB565(0xB6A136), RGB565(0x735797), RGB565(0x6F35FC), RGB565(0x705746), RGB565(0xB7B7CE), RGB565(0xD685AD),
};

uint16_t battleTypeColour(uint8_t t) { return t < TY_COUNT ? TYPE_COLOURS[t] : RGB565(0x888888); }

// ---- type chart: attacker -> super effective, not very effective, no effect -----

struct ChartRow { uint8_t strong[6], weak[8], none[2]; };
#define NO_ TY_NONE
static const ChartRow CHART[TY_COUNT] = {
  /* Normal   */ { { NO_ }, { TY_ROCK, TY_STEEL, NO_ }, { TY_GHOST, NO_ } },
  /* Fire     */ { { TY_BUG, TY_STEEL, TY_GRASS, TY_ICE, NO_ }, { TY_ROCK, TY_FIRE, TY_WATER, TY_DRAGON, NO_ }, { NO_ } },
  /* Water    */ { { TY_GROUND, TY_ROCK, TY_FIRE, NO_ }, { TY_WATER, TY_GRASS, TY_DRAGON, NO_ }, { NO_ } },
  /* Electric */ { { TY_FLYING, TY_WATER, NO_ }, { TY_GRASS, TY_ELECTRIC, TY_DRAGON, NO_ }, { TY_GROUND, NO_ } },
  /* Grass    */ { { TY_GROUND, TY_ROCK, TY_WATER, NO_ },
                   { TY_FLYING, TY_POISON, TY_BUG, TY_STEEL, TY_FIRE, TY_GRASS, TY_DRAGON, NO_ }, { NO_ } },
  /* Ice      */ { { TY_FLYING, TY_GROUND, TY_GRASS, TY_DRAGON, NO_ }, { TY_STEEL, TY_FIRE, TY_WATER, TY_ICE, NO_ }, { NO_ } },
  /* Fighting */ { { TY_NORMAL, TY_ROCK, TY_STEEL, TY_ICE, TY_DARK, NO_ },
                   { TY_FLYING, TY_POISON, TY_BUG, TY_PSYCHIC, TY_FAIRY, NO_ }, { TY_GHOST, NO_ } },
  /* Poison   */ { { TY_GRASS, TY_FAIRY, NO_ }, { TY_POISON, TY_GROUND, TY_ROCK, TY_GHOST, NO_ }, { TY_STEEL, NO_ } },
  /* Ground   */ { { TY_POISON, TY_ROCK, TY_STEEL, TY_FIRE, TY_ELECTRIC, NO_ }, { TY_BUG, TY_GRASS, NO_ }, { TY_FLYING, NO_ } },
  /* Flying   */ { { TY_FIGHTING, TY_BUG, TY_GRASS, NO_ }, { TY_ROCK, TY_STEEL, TY_ELECTRIC, NO_ }, { NO_ } },
  /* Psychic  */ { { TY_FIGHTING, TY_POISON, NO_ }, { TY_STEEL, TY_PSYCHIC, NO_ }, { TY_DARK, NO_ } },
  /* Bug      */ { { TY_GRASS, TY_PSYCHIC, TY_DARK, NO_ },
                   { TY_FIGHTING, TY_FLYING, TY_POISON, TY_GHOST, TY_STEEL, TY_FIRE, TY_FAIRY, NO_ }, { NO_ } },
  /* Rock     */ { { TY_FLYING, TY_BUG, TY_FIRE, TY_ICE, NO_ }, { TY_FIGHTING, TY_GROUND, TY_STEEL, NO_ }, { NO_ } },
  /* Ghost    */ { { TY_GHOST, TY_PSYCHIC, NO_ }, { TY_DARK, NO_ }, { TY_NORMAL, NO_ } },
  /* Dragon   */ { { TY_DRAGON, NO_ }, { TY_STEEL, NO_ }, { TY_FAIRY, NO_ } },
  /* Dark     */ { { TY_GHOST, TY_PSYCHIC, NO_ }, { TY_FIGHTING, TY_DARK, TY_FAIRY, NO_ }, { NO_ } },
  /* Steel    */ { { TY_ROCK, TY_ICE, TY_FAIRY, NO_ }, { TY_STEEL, TY_FIRE, TY_WATER, TY_ELECTRIC, NO_ }, { NO_ } },
  /* Fairy    */ { { TY_FIGHTING, TY_DRAGON, TY_DARK, NO_ }, { TY_POISON, TY_STEEL, TY_FIRE, NO_ }, { NO_ } },
};
#undef NO_

static bool listed(const uint8_t *list, uint8_t n, uint8_t t) {
  for (uint8_t i = 0; i < n && list[i] != TY_NONE; i++)
    if (list[i] == t) return true;
  return false;
}

double battleChart(uint8_t attack, const uint8_t defence[2]) {
  if (attack >= TY_COUNT) return 1;
  const ChartRow &row = CHART[attack];
  double m = 1;
  for (int i = 0; i < 2; i++) {
    uint8_t t = defence[i];
    if (t == TY_NONE) continue;
    if (listed(row.none, 2, t)) m = 0;
    else if (listed(row.strong, 6, t)) m *= 2;
    else if (listed(row.weak, 8, t)) m *= 0.5;
  }
  return m;
}

double battleEffect(double raw) {
  if (raw == 0) return 0.25;
  if (raw < 0.3) return 0.5;
  if (raw < 0.9) return 0.7;
  if (raw < 1.1) return 1;
  if (raw < 3) return 1.5;
  return 2;
}

// ---- moves ----------------------------------------------------------------------

static const BMove TACKLE = { "Tackle", TY_NORMAL, 40, false };

// a move of each type for the few species with none to learn (Abra, Ditto...)
static const BMove FALLBACK[TY_COUNT] = {
  { "Headbutt", TY_NORMAL, 70, false },     { "Flame Wheel", TY_FIRE, 60, false },
  { "Water Pulse", TY_WATER, 60, true },    { "Spark", TY_ELECTRIC, 65, false },
  { "Magical Leaf", TY_GRASS, 60, true },   { "Aurora Beam", TY_ICE, 65, true },
  { "Brick Break", TY_FIGHTING, 75, false }, { "Sludge", TY_POISON, 65, true },
  { "Bulldoze", TY_GROUND, 60, false },     { "Wing Attack", TY_FLYING, 60, false },
  { "Psybeam", TY_PSYCHIC, 65, true },      { "Bug Bite", TY_BUG, 60, false },
  { "Rock Tomb", TY_ROCK, 60, false },      { "Ominous Wind", TY_GHOST, 60, true },
  { "Dragon Breath", TY_DRAGON, 60, true }, { "Bite", TY_DARK, 60, false },
  { "Metal Claw", TY_STEEL, 50, false },    { "Draining Kiss", TY_FAIRY, 50, true },
};

static bool known(int16_t dex) { return dex >= 1 && dex <= 151 && dex <= DEX_COUNT; }

static BMove moveAt(uint8_t i) {
  const BattleMoveRow &r = BATTLE_MOVES[i];
  BMove m;
  m.name = r.name; m.type = r.type; m.power = r.power; m.special = r.special != 0;
  return m;
}

uint8_t battleMoveset(int16_t dex, uint16_t level, BMove out[4]) {
  if (!known(dex)) { out[0] = TACKLE; return 1; }
  const BattleSpeciesRow &s = BATTLE_SPECIES[dex];
  if (!s.count) {
    uint8_t t = s.type[0] < TY_COUNT ? s.type[0] : (uint8_t)TY_NORMAL;
    out[0] = TACKLE;
    if (FALLBACK[t] == TACKLE) return 1;
    out[1] = FALLBACK[t];
    return 2;
  }
  // every move learned up to `level`, in order; one learned again moves to the end
  BMove list[64];
  uint8_t n = 0;
  for (uint16_t i = 0; i < s.count; i++) {
    const BattleLearnRow &e = BATTLE_LEARN[s.first + i];
    if (e.level > level) continue;
    BMove m = moveAt(e.move);
    uint8_t k = 0;
    for (uint8_t j = 0; j < n; j++)
      if (list[j] != m) list[k++] = list[j];
    n = k;
    if (n == 64) {  // never with this data; keep the newest
      memmove(list, list + 1, sizeof(BMove) * 63);
      n = 63;
    }
    list[n++] = m;
  }
  if (!n) { out[0] = TACKLE; return 1; }
  uint8_t from = n > 4 ? n - 4 : 0;
  for (uint8_t i = from; i < n; i++) out[i - from] = list[i];
  return n - from;
}

void battlePicks(Fighter &f, int16_t dex, uint16_t level) {
  f.types[0] = f.types[1] = TY_NONE;
  if (known(dex)) {
    f.types[0] = BATTLE_SPECIES[dex].type[0];
    f.types[1] = BATTLE_SPECIES[dex].type[1];
  }
  f.nMoves = battleMoveset(dex, level, f.moves);
  auto score = [&](const BMove &m) { return m.power * (f.hasType(m.type) ? 1.5 : 1.0); };
  // the strong move: the hardest-hitting, counting the bonus for its own type
  BMove strong = f.moves[0];
  for (uint8_t i = 0; i < f.nMoves; i++) {
    const BMove &m = f.moves[i];
    if (score(m) > score(strong) || (score(m) == score(strong) && f.hasType(m.type))) strong = m;
  }
  // the quick one: the best of the rest up to power 75 (or of the rest)
  bool anyLight = false;
  for (uint8_t i = 0; i < f.nMoves; i++)
    if (f.moves[i] != strong && f.moves[i].power <= 75) anyLight = true;
  bool found = false;
  BMove quick = strong;
  for (uint8_t i = 0; i < f.nMoves; i++) {
    const BMove &m = f.moves[i];
    if (m == strong || (anyLight && m.power > 75)) continue;
    if (!found || score(m) > score(quick)) { quick = m; found = true; }  // the first of equals
  }
  f.strong = strong;
  f.quick = quick;
}

void battleFighter(Fighter &f, int16_t dex, uint16_t level, bool shiny, double atk, double def, double spe) {
  f = Fighter();
  f.dex = dex;
  f.level = level;
  f.shiny = shiny;
  uint8_t hp = (dex >= 1 && dex <= DEX_COUNT) ? DEX_TBL[dex].bHp : 50;
  f.maxHP = hp + level * 2.0 + 20;
  f.atk = atk; f.def = def; f.spe = spe;
  battlePicks(f, dex, level);
}

void battleWildFighter(Fighter &f, int16_t dex, uint16_t level, bool shiny) {
  const DexEntry &d = DEX_TBL[(dex >= 1 && dex <= DEX_COUNT) ? dex : 0];
  battleFighter(f, dex, level, shiny, d.bAtk + level, d.bDef + level, d.bSpe + level);
}

// ---- damage ---------------------------------------------------------------------

static double stab(const BMove &m, const Fighter &f) { return f.hasType(m.type) ? 1.25 : 1; }
static double atkRatio(const Fighter &a, const Fighter &d) { return pow(a.atk / (d.def > 1 ? d.def : 1), 0.6); }

double battleTapDamage(const Fighter &me, const Fighter &foe, const BMove &m, double roll, bool crit) {
  double eff = battleEffect(battleChart(m.type, foe.types));
  double dmg = foe.maxHP / 26 * atkRatio(me, foe) * pow(m.power / 45.0, 0.5) * eff * stab(m, me) * (crit ? 1.5 : 1) * roll;
  return dmg > 1 ? dmg : 1;
}

double battleStrongDamage(const Fighter &me, const Fighter &foe, const BMove &m, double roll, bool crit) {
  double eff = battleEffect(battleChart(m.type, foe.types));
  double dmg = foe.maxHP / 26 * 3 * pow(m.power / 70.0, 0.5) * atkRatio(me, foe) * eff * stab(m, me) * (crit ? 1.5 : 1) * roll;
  return dmg > 3 ? dmg : 3;
}

double battleFoeDamage(const Fighter &foe, const Fighter &me, const BMove &m, double roll) {
  double eff = battleEffect(battleChart(m.type, me.types));
  double dmg = me.maxHP / 5.5 * atkRatio(foe, me) * pow(m.power / 55.0, 0.5) * eff * stab(m, foe) * roll;
  return dmg > 1 ? dmg : 1;
}

// ---- the wild one -----------------------------------------------------------------

static double unit() { return random(1000000) / 1000000.0; }  // [0, 1)
static double roll() { return 0.85 + unit() * 0.3; }

int16_t battlePickFoe(uint8_t biome, int16_t mine, bool *shiny) {
  int16_t legendary[DEX_COUNT], local[DEX_COUNT], others[DEX_COUNT];
  int nl = 0, nloc = 0, no = 0;
  for (int16_t d = 1; d <= DEX_COUNT && d <= 151; d++) {
    if (d == mine) continue;
    if (DEX_TBL[d].rarity == R_LEGENDARIO) { legendary[nl++] = d; continue; }
    others[no++] = d;
    if (DEX_TBL[d].biome == biome) local[nloc++] = d;
  }
  double r = unit();
  int16_t dex;
  if (r < 0.03 && nl) dex = legendary[random(nl)];
  else if (r < 0.65 && nloc) dex = local[random(nloc)];
  else dex = no ? others[random(no)] : 25;
  if (shiny) *shiny = random(64) == 0;
  return dex;
}

uint16_t battleFoeLevel(uint16_t level) {
  int lv = (int)level + (int)random(-2, 4);
  return lv < 1 ? 1 : (uint16_t)lv;
}

// ---- one battle ---------------------------------------------------------------------

void WildBattle::begin(const Fighter &mine, const Fighter &wild, uint32_t now) {
  me = mine;
  foe = wild;
  phase = BP_INTRO;
  myHP = me.maxHP;
  foeHP = foe.maxHP;
  charge = 0;
  tackles = specials = 0;
  for (auto &s : strikes) s.used = false;
  for (auto &p : popups) p.used = false;
  for (auto &p : pending) p.used = false;
  uint32_t past = now - 100000;  // "long ago", without a special value
  introAt = now;
  fightSince = endAt = past;
  lastTackle = lastSpecial = foeHurtAt = myHurtAt = foeStrikeAt = dodgeAt = lastEffectNote = past;
  warning = false;
  warnAt = past;
  foeArmed = false;
  bannerShown = false;
  foeNext = foe.quick;
  events = 0;
}

void WildBattle::fight(uint32_t now) {
  if (phase != BP_INTRO) return;
  phase = BP_FIGHT;
  fightSince = now;
  nextFoeAttack = now + 1600;
  foeArmed = true;
}

bool WildBattle::tap(uint32_t now) {
  if (phase != BP_FIGHT || since(now, lastTackle) < (int32_t)TACKLE_COOLDOWN_MS || since(now, dodgeAt) <= 300)
    return false;
  lastTackle = now;
  tackles++;
  const BMove &m = me.quick;
  double raw = battleChart(m.type, foe.types);
  bool crit = random(16) == 0;
  double dmg = battleTapDamage(me, foe, m, roll(), crit);
  // say how well it works now and then, not on every tap
  bool note = crit || (raw != 1 && since(now, lastEffectNote) > 3000);
  hit(true, m, dmg, raw, crit, false, note, now);
  if (charge < TAPS_PER_CHARGE) charge++;
  events |= BE_TAP;
  return true;
}

bool WildBattle::special(uint32_t now) {
  if (phase != BP_FIGHT || !chargeFull()) return false;
  charge = 0;
  specials++;
  lastSpecial = lastTackle = now;
  const BMove &m = me.strong;
  double raw = battleChart(m.type, foe.types);
  bool crit = random(16) == 0;
  double dmg = battleStrongDamage(me, foe, m, roll(), crit);
  bannerByFoe = false;
  bannerMove = m;
  bannerAt = now;
  bannerShown = true;
  hit(true, m, dmg, raw, crit, true, true, now);
  events |= BE_STRONG;
  return true;
}

bool WildBattle::dodge(uint32_t now, int dir) {
  if (phase != BP_FIGHT || since(now, dodgeAt) <= 500) return false;
  dodgeAt = now;
  dodgeDir = dir >= 0 ? 1 : -1;
  return true;
}

void WildBattle::popup(uint32_t at, uint16_t value, uint8_t note, bool onFoe, bool big) {
  // the free slot, or the oldest
  int k = 0;
  for (int i = 0; i < MAX_POPUPS; i++) {
    if (!popups[i].used) { k = i; break; }
    if (since(popups[k].at, popups[i].at) > 0) k = i;
  }
  BattlePopup &p = popups[k];
  p.used = true;
  p.at = at;
  p.value = value;
  p.note = note;
  p.onFoe = onFoe;
  p.big = big;
  p.dx = (int8_t)random(-10, 11);
}

void WildBattle::hit(bool onFoe, const BMove &m, double dmg, double raw, bool crit, bool strong, bool note, uint32_t now) {
  int k = 0;
  for (int i = 0; i < MAX_STRIKES; i++) {
    if (!strikes[i].used || since(now, strikes[i].at) > (int32_t)strikes[i].lengthMs()) { k = i; break; }
    if (since(strikes[k].at, strikes[i].at) > 0) k = i;
  }
  BattleStrike &s = strikes[k];
  s.used = true;
  s.move = m;
  s.byMe = onFoe;
  s.strong = strong;
  s.at = now;
  s.seed = (uint16_t)random(65536);
  uint32_t impact = now + s.impactMs();
  if (onFoe) foeHurtAt = impact;
  else myHurtAt = impact;
  int slot = -1;
  for (int i = 0; i < MAX_PENDING; i++)
    if (!pending[i].used) { slot = i; break; }
  if (slot < 0) {  // full: the earliest lands now
    slot = 0;
    for (int i = 1; i < MAX_PENDING; i++)
      if (since(pending[slot].at, pending[i].at) > 0) slot = i;
    land(pending[slot].at);
  }
  pending[slot] = { impact, dmg, onFoe, true };
  popup(impact, (uint16_t)lround(dmg), BN_DAMAGE, onFoe, strong);
  if (note) {
    lastEffectNote = now;
    uint32_t later = impact + 250;
    if (crit) popup(later, 0, BN_CRIT, onFoe, false);
    else if (raw > 1) popup(later, 0, BN_SUPER, onFoe, false);
    else if (raw < 1) popup(later, 0, raw == 0 ? BN_BARELY : BN_NOT_VERY, onFoe, false);
  }
}

void WildBattle::land(uint32_t now) {
  // in the order they were sent
  for (;;) {
    int k = -1;
    for (int i = 0; i < MAX_PENDING; i++)
      if (pending[i].used && since(now, pending[i].at) >= 0 && (k < 0 || since(pending[k].at, pending[i].at) > 0)) k = i;
    if (k < 0) return;
    Pending d = pending[k];
    pending[k].used = false;
    if (phase != BP_FIGHT) continue;
    if (d.onFoe) {
      foeHP = foeHP - d.dmg > 0 ? foeHP - d.dmg : 0;
      events |= BE_HIT_FOE;
      if (foeHP <= 0) finish(BP_WON, d.at);
    } else {
      myHP = myHP - d.dmg > 0 ? myHP - d.dmg : 0;
      events |= BE_HIT_ME;
      if (myHP <= 0) finish(BP_LOST, d.at);
    }
  }
}

BMove WildBattle::chooseFoeMove() const {
  // mostly its lighter moves, now and then its best
  if (unit() < 0.3 || foe.nMoves == 1) return foe.strong;
  BMove rest[4];
  uint8_t n = 0;
  for (uint8_t i = 0; i < foe.nMoves; i++)
    if (foe.moves[i] != foe.strong) rest[n++] = foe.moves[i];
  return n ? rest[random(n)] : foe.quick;
}

void WildBattle::tick(uint32_t now) {
  for (auto &p : popups)
    if (p.used && since(now, p.at) > (int32_t)POPUP_MS) p.used = false;
  for (auto &s : strikes)
    if (s.used && since(now, s.at) > (int32_t)s.lengthMs()) s.used = false;
  if (bannerShown && since(now, bannerAt) >= (int32_t)BANNER_MS) bannerShown = false;
  land(now);
  if (phase != BP_FIGHT) return;
  if (!warning && foeArmed && since(now, nextFoeAttack) >= 0) {
    warning = true;
    warnAt = now;
    foeNext = chooseFoeMove();
    events |= BE_WARN;
  }
  if (warning && since(now, warnAt) >= (int32_t)WARN_MS) {
    warning = false;
    foeStrikeAt = now;
    const BMove m = foeNext;
    bannerByFoe = true;
    bannerMove = m;
    bannerAt = now;
    bannerShown = true;
    // a dodge from just before the warning up to the hit avoids it
    if (since(dodgeAt, warnAt) > -150) {
      int k = 0;
      for (int i = 0; i < MAX_STRIKES; i++)
        if (!strikes[i].used) { k = i; break; }
      BattleStrike &s = strikes[k];
      s.used = true; s.move = m; s.byMe = false; s.strong = false; s.at = now; s.seed = (uint16_t)random(65536);
      popup(now + s.impactMs(), 0, BN_DODGED, false, false);
      events |= BE_DODGED;
    } else {
      double raw = battleChart(m.type, me.types);
      bool strong = m == foe.strong && foe.nMoves > 1;
      double dmg = battleFoeDamage(foe, me, m, roll());
      hit(false, m, dmg, raw, false, strong, raw != 1, now);
    }
    double pace = pow(me.spe / (foe.spe > 1 ? foe.spe : 1), 0.4);
    double next = 2300 * pace * (0.8 + unit() * 0.4);
    if (next < 1300) next = 1300;
    if (next > 3500) next = 3500;
    nextFoeAttack = now + (uint32_t)next;
  }
}

void WildBattle::finish(BattlePhase end, uint32_t now) {
  if (phase != BP_FIGHT) return;
  phase = end;
  warning = false;
  foeArmed = false;
  endAt = now;
  events |= BE_END;
}
