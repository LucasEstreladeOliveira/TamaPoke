#pragma once
#include <Arduino.h>

// Wild battles, ported from the watch app (watch/App/Views/BattleView.swift and
// watch/App/Game/Moves.swift). Pure game logic, no drawing: the sketch draws it
// and feeds it the time and the touches; the host tests run it as is.
//
// A wild Pokemon of the pet's habitat appears at a level near its own. Tap to
// attack with its quick move, which also fills a gauge for its strong move;
// swipe to dodge when the wild one winds up (it warns first, showing its move's
// type). Moves are each species' own: the last four damaging moves it learned
// by its level (battle_moves.h, from the watch's moves.json), with the type
// chart, the bonus for its own type and the odd critical hit. Winning trains
// STRENGTH through Pet::trainStrength, as on the watch.

// types, in the order of battle_moves.h (and of the watch's moves.json)
enum : uint8_t {
  TY_NORMAL = 0, TY_FIRE, TY_WATER, TY_ELECTRIC, TY_GRASS, TY_ICE, TY_FIGHTING, TY_POISON, TY_GROUND,
  TY_FLYING, TY_PSYCHIC, TY_BUG, TY_ROCK, TY_GHOST, TY_DRAGON, TY_DARK, TY_STEEL, TY_FAIRY,
  TY_COUNT, TY_NONE = 255
};

struct BMove {
  const char *name = "Tackle";
  uint8_t type = TY_NORMAL;
  uint8_t power = 40;
  bool special = false;
  bool operator==(const BMove &o) const;
  bool operator!=(const BMove &o) const { return !(*this == o); }
};

struct Fighter {
  int16_t dex = 0;
  uint16_t level = 1;
  bool shiny = false;
  double maxHP = 1, atk = 1, def = 1, spe = 1;
  uint8_t types[2] = { TY_NONE, TY_NONE };
  BMove moves[4];
  uint8_t nMoves = 1;
  BMove quick, strong;  // quick: what a tap uses; strong: the charged attack
  bool hasType(uint8_t t) const { return t != TY_NONE && (types[0] == t || types[1] == t); }
};

// ---- the rules -----------------------------------------------------------------

const char *battleTypeName(uint8_t t);
uint16_t battleTypeColour(uint8_t t);  // RGB565, the watch's type colours
// the type chart (Gen 6 on, with Fairy): x0, x1/4, x1/2, x1, x2 or x4
double battleChart(uint8_t attack, const uint8_t defence[2]);
// how hard it hits here, tamed for a friendly spar: no effect is x1/4, x4 is x2
double battleEffect(double raw);
// the damaging moves it knows at `level`: the last four learned (out: up to 4)
uint8_t battleMoveset(int16_t dex, uint16_t level, BMove out[4]);
// its types, moves, quick and strong move at `level`
void battlePicks(Fighter &f, int16_t dex, uint16_t level);
// your Pokemon: its own battle stats (Pet::atkStat...); HP from its base HP
void battleFighter(Fighter &f, int16_t dex, uint16_t level, bool shiny, double atk, double def, double spe);
// a wild one: a plain gene and no training (base + level)
void battleWildFighter(Fighter &f, int16_t dex, uint16_t level, bool shiny);

// damage before the random roll and the critical hit are known (roll 0.85-1.15)
double battleTapDamage(const Fighter &me, const Fighter &foe, const BMove &m, double roll, bool crit);
double battleStrongDamage(const Fighter &me, const Fighter &foe, const BMove &m, double roll, bool crit);
double battleFoeDamage(const Fighter &foe, const Fighter &me, const BMove &m, double roll);

// mostly one of your habitat; legendaries are rare (3%), shinies rarer (1/64)
int16_t battlePickFoe(uint8_t biome, int16_t mine, bool *shiny);
uint16_t battleFoeLevel(uint16_t level);  // -2 to +3 around yours, at least 1

// ---- one battle ------------------------------------------------------------------

enum BattlePhase : uint8_t { BP_INTRO, BP_FIGHT, BP_WON, BP_LOST };
// what a popup says, besides the damage
enum : uint8_t { BN_DAMAGE = 0, BN_CRIT, BN_SUPER, BN_NOT_VERY, BN_BARELY, BN_DODGED };
// what happened since the last takeEvents() (sounds)
enum : uint8_t {
  BE_TAP = 1, BE_STRONG = 2, BE_HIT_FOE = 4, BE_HIT_ME = 8, BE_WARN = 16, BE_DODGED = 32, BE_END = 64,
};

struct BattleStrike {  // a move's effect, from its user to its target
  BMove move;
  bool byMe = false, strong = false, used = false;
  uint32_t at = 0;
  uint16_t seed = 0;
  // when it lands: a special move flies across first; a physical one lands at the lunge's peak
  uint32_t impactMs() const { return move.special ? (strong ? 420 : 300) : 120; }
  uint32_t lengthMs() const { return impactMs() + (strong ? 850 : 500); }
};

struct BattlePopup {
  uint32_t at = 0;
  uint16_t value = 0;
  uint8_t note = BN_DAMAGE;
  bool onFoe = false, big = false, used = false;
  int8_t dx = 0;
};

class WildBattle {
 public:
  static const uint32_t WARN_MS = 750;            // the "!" before it attacks
  static const uint32_t TACKLE_COOLDOWN_MS = 280;
  static const uint32_t LUNGE_MS = 240;
  static const uint32_t BANNER_MS = 1600;
  static const uint32_t POPUP_MS = 1100;
  static const uint8_t TAPS_PER_CHARGE = 9;
  static const uint8_t MAX_STRIKES = 6, MAX_POPUPS = 10, MAX_PENDING = 8;

  Fighter me, foe;
  BattlePhase phase = BP_INTRO;
  double myHP = 0, foeHP = 0;
  uint8_t charge = 0;  // taps toward the strong move, full at TAPS_PER_CHARGE
  uint16_t tackles = 0, specials = 0;
  BattleStrike strikes[MAX_STRIKES];
  BattlePopup popups[MAX_POPUPS];

  void begin(const Fighter &mine, const Fighter &wild, uint32_t now);
  void fight(uint32_t now);
  bool tap(uint32_t now);              // the quick move; false if too soon
  bool special(uint32_t now);          // the strong move, once the gauge is full
  bool dodge(uint32_t now, int dir);   // dir: -1 left, +1 right
  void tick(uint32_t now);             // damage landing, the wild one's turns
  uint8_t takeEvents() { uint8_t e = events; events = 0; return e; }

  bool chargeFull() const { return charge >= TAPS_PER_CHARGE; }
  bool over() const { return phase == BP_WON || phase == BP_LOST; }
  // training for Pet::trainStrength: every tap, a strong move counts 4, winning 16 more
  uint16_t trainingHits() const { return tackles + specials * 4 + (phase == BP_WON ? 16 : 0); }

  // ---- for drawing (times in ms; all safe across millis() rollover) ----
  uint32_t introAt = 0, fightSince = 0, endAt = 0;
  uint32_t lastTackle = 0, lastSpecial = 0, foeHurtAt = 0, myHurtAt = 0, foeStrikeAt = 0, dodgeAt = 0;
  int8_t dodgeDir = -1;
  bool warning = false;          // winding up: the hit lands WARN_MS after warnAt
  uint32_t warnAt = 0;
  BMove foeNext;                 // what it's winding up
  // the banner: "<who> used <move>!"
  bool bannerByFoe = false;
  BMove bannerMove;
  uint32_t bannerAt = 0;
  bool bannerShown = false;

  static int32_t since(uint32_t now, uint32_t t) { return (int32_t)(now - t); }

 private:
  struct Pending { uint32_t at; double dmg; bool onFoe, used; };
  Pending pending[MAX_PENDING] = {};
  uint32_t nextFoeAttack = 0, lastEffectNote = 0;
  bool foeArmed = false;
  uint8_t events = 0;

  void hit(bool onFoe, const BMove &m, double dmg, double raw, bool crit, bool strong, bool note, uint32_t now);
  void land(uint32_t now);
  void finish(BattlePhase end, uint32_t now);
  BMove chooseFoeMove() const;
  void popup(uint32_t at, uint16_t value, uint8_t note, bool onFoe, bool big);
};
