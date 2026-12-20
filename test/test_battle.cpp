// Wild battles (battle.cpp): the rules ported from the watch app. The expected
// numbers below were taken from the watch's own code (Moves.swift, TypeChart.swift,
// BattleView.swift) run on the same data; the battle's damage, moves and type
// chart must stay equal to the watch's.
#include "framework.h"
#include <cmath>
#include <string>
#include "../battle.h"
#include "../dexsel.h"

static std::string moveNames(const Fighter &f) {
  std::string s;
  for (int i = 0; i < f.nMoves; i++) {
    if (i) s += ",";
    s += f.moves[i].name;
  }
  return s;
}

static void checkPicks(int dex, int level, const char *quick, const char *strong, const char *all) {
  Fighter f;
  battlePicks(f, dex, level);
  CHECK_STREQ(f.quick.name, quick);
  CHECK_STREQ(f.strong.name, strong);
  std::string names = moveNames(f);
  CHECK_STREQ(names.c_str(), all);
}

#define CHECK_NEAR(a, b) CHECK_MSG(std::fabs((a) - (b)) < 1e-5, #a " != " #b)

TEST(Battle, MovesAreTheWatchMoves) {
  checkPicks(4, 5, "Scratch", "Ember", "Scratch,Ember");
  checkPicks(4, 20, "Slash", "Fire Fang", "Ember,Dragon Breath,Fire Fang,Slash");
  checkPicks(4, 36, "Slash", "Inferno", "Slash,Flamethrower,Fire Spin,Inferno");
  checkPicks(25, 30, "Spark", "Iron Tail", "Nuzzle,Feint,Spark,Iron Tail");
  // nothing damaging to learn: Tackle and a move of its type
  checkPicks(132, 20, "Tackle", "Headbutt", "Tackle,Headbutt");
  checkPicks(63, 100, "Tackle", "Psybeam", "Tackle,Psybeam");
  // no move yet at its level: Tackle
  checkPicks(129, 1, "Tackle", "Tackle", "Tackle");
}

TEST(Battle, TypesAndChart) {
  Fighter f;
  battlePicks(f, 6, 50);
  CHECK_EQ(f.types[0], (uint8_t)TY_FIRE);
  CHECK_EQ(f.types[1], (uint8_t)TY_FLYING);
  battlePicks(f, 143, 50);
  CHECK_EQ(f.types[0], (uint8_t)TY_NORMAL);
  CHECK_EQ(f.types[1], (uint8_t)TY_NONE);

  uint8_t ghost[2] = { TY_GHOST, TY_NONE }, grassBug[2] = { TY_GRASS, TY_BUG };
  uint8_t waterDragon[2] = { TY_WATER, TY_DRAGON }, groundFlying[2] = { TY_GROUND, TY_FLYING };
  CHECK_NEAR(battleChart(TY_NORMAL, ghost), 0.0);
  CHECK_NEAR(battleEffect(0), 0.25);  // nothing does nothing at all
  CHECK_NEAR(battleChart(TY_FIRE, grassBug), 4.0);
  CHECK_NEAR(battleEffect(4), 2.0);   // x4 is x2
  CHECK_NEAR(battleChart(TY_WATER, waterDragon), 0.25);
  CHECK_NEAR(battleEffect(0.25), 0.5);
  CHECK_NEAR(battleChart(TY_ELECTRIC, groundFlying), 0.0);  // no effect wins over x2
  CHECK_NEAR(battleEffect(0.5), 0.7);
  CHECK_NEAR(battleEffect(2), 1.5);
}

TEST(Battle, DamageIsTheWatchDamage) {
  struct Case { int a, la, b, lb; const char *move; double tap, strong, foe; };
  const Case cases[] = {
    { 4, 20, 1, 12, "Ember", 6.684105, 16.077620, 28.581093 },
    { 4, 20, 1, 12, "Slash", 4.715861, 11.343302, 20.164924 },
    { 7, 9, 4, 20, "Water Gun", 6.338806, 15.247054, 27.104601 },
    { 25, 30, 7, 9, "Spark", 7.723329, 18.577318, 33.024792 },
    { 25, 30, 7, 9, "Iron Tail", 3.576388, 8.602469, 15.292560 },
    { 149, 100, 6, 50, "Aqua Tail", 23.200729, 55.805901, 99.205832 },
  };
  for (const Case &c : cases) {
    Fighter me, foe;
    battleWildFighter(me, c.a, c.la, false);
    battleWildFighter(foe, c.b, c.lb, false);
    const BMove *m = nullptr;
    for (int i = 0; i < me.nMoves; i++)
      if (std::string(me.moves[i].name) == c.move) m = &me.moves[i];
    CHECK(m != nullptr);
    if (!m) continue;
    CHECK_NEAR(battleTapDamage(me, foe, *m, 1, false), c.tap);
    CHECK_NEAR(battleStrongDamage(me, foe, *m, 1, false), c.strong);
    CHECK_NEAR(battleFoeDamage(me, foe, *m, 1), c.foe);  // as if it were the wild one
  }
  // the roll and the critical hit scale it
  Fighter me, foe;
  battleWildFighter(me, 25, 30, false);
  battleWildFighter(foe, 7, 9, false);
  CHECK_NEAR(battleTapDamage(me, foe, me.moves[2], 1.15, true), 7.723329 * 1.15 * 1.5);
}

TEST(Battle, FightersStats) {
  Fighter f;
  battleWildFighter(f, 25, 30, false);  // Pikachu: 35 / 55 / 40 / 90
  CHECK_NEAR(f.maxHP, 35 + 60 + 20.0);
  CHECK_NEAR(f.atk, 85.0);
  CHECK_NEAR(f.def, 70.0);
  CHECK_NEAR(f.spe, 120.0);
  battleFighter(f, 25, 30, false, 99, 88, 77);  // yours: its own battle stats
  CHECK_NEAR(f.atk, 99.0);
  CHECK_NEAR(f.maxHP, 115.0);
}

TEST(Battle, WildOneIsNearYourLevelAndNeverYours) {
  randomSeed(7);
  int local = 0;
  for (int i = 0; i < 2000; i++) {
    bool shiny = false;
    int16_t d = battlePickFoe(DEX_TBL[25].biome, 25, &shiny);
    CHECK_RANGE(d, 1, 151);
    CHECK(d != 25);
    if (DEX_TBL[d].biome == DEX_TBL[25].biome) local++;
    uint16_t lv = battleFoeLevel(20);
    CHECK_RANGE(lv, 18, 23);
  }
  CHECK_MSG(local > 1200, "mostly from its own habitat");
  for (int i = 0; i < 50; i++) CHECK(battleFoeLevel(1) >= 1);
}

// a battle between two fixed Pokemon, started at `t0`
static void startBattle(WildBattle &b, uint32_t t0) {
  Fighter me, foe;
  battleFighter(me, 4, 20, false, 60, 50, 70);
  battleWildFighter(foe, 1, 18, false);
  b.begin(me, foe, t0);
}

TEST(Battle, TapsHaveACooldownAndFillTheGauge) {
  randomSeed(3);
  WildBattle b;
  uint32_t t = 1000;
  startBattle(b, t);
  CHECK(!b.tap(t));  // not before Fight
  b.fight(t);
  CHECK(b.tap(t));
  CHECK(!b.tap(t + 100));  // too soon
  CHECK(!b.special(t + 100));
  for (int i = 1; i < 9; i++) CHECK(b.tap(t + i * 300));
  CHECK(b.chargeFull());
  CHECK_EQ(b.tackles, (uint16_t)9);
  CHECK(b.special(t + 2800));
  CHECK_EQ(b.charge, (uint8_t)0);
  CHECK_EQ(b.specials, (uint16_t)1);
  CHECK(b.bannerShown && !b.bannerByFoe);
  CHECK(b.takeEvents() & BE_STRONG);
}

TEST(Battle, DamageLandsLaterAndOnce) {
  randomSeed(5);
  WildBattle b;
  uint32_t t = 5000;
  startBattle(b, t);
  b.fight(t);
  double hp = b.foeHP;
  CHECK(b.tap(t));
  b.tick(t + 50);
  CHECK_NEAR(b.foeHP, hp);  // still on its way
  b.tick(t + 130);
  CHECK(b.foeHP < hp);
  double after = b.foeHP;
  b.tick(t + 500);
  CHECK_NEAR(b.foeHP, after);
}

// runs the clock to the wild one's first hit; dodges first if asked
static double firstFoeHit(bool dodgeIt, uint32_t t0) {
  WildBattle b;
  startBattle(b, t0);
  b.fight(t0);
  uint32_t t = t0;
  while (!b.warning && t - t0 < 5000) b.tick(t += 10);
  CHECK(b.warning);
  CHECK(WildBattle::since(t, t0) >= 1600);  // the first one comes after 1.6 s
  if (dodgeIt) CHECK(b.dodge(t + 200, 1));
  for (uint32_t end = t + 1500; WildBattle::since(end, t) > 0; t += 10) b.tick(t);
  CHECK(b.bannerByFoe);
  return b.me.maxHP - b.myHP;
}

TEST(Battle, SwipeDodgesTheWarnedHit) {
  randomSeed(11);
  CHECK(firstFoeHit(false, 0) > 0);
  randomSeed(11);
  CHECK_NEAR(firstFoeHit(true, 0), 0.0);
}

TEST(Battle, WinningTrainsStrengthAsOnTheWatch) {
  randomSeed(9);
  WildBattle b;
  uint32_t t = 0;
  startBattle(b, t);
  b.fight(t);
  int guard = 0;
  while (!b.over() && guard++ < 20000) {
    t += 10;
    if (b.chargeFull()) b.special(t);
    else b.tap(t);
    if (b.warning) b.dodge(t, -1);
    b.tick(t);
  }
  CHECK_EQ(b.phase, BP_WON);
  CHECK(b.foeHP <= 0);
  CHECK_EQ(b.trainingHits(), (uint16_t)(b.tackles + b.specials * 4 + 16));
  CHECK(b.takeEvents() & BE_END);
  // nothing changes after the end
  uint16_t taps = b.tackles;
  CHECK(!b.tap(t + 1000));
  b.tick(t + 5000);
  CHECK_EQ(b.tackles, taps);
  CHECK_EQ(b.phase, BP_WON);
}

TEST(Battle, LosingEndsItWithoutTheWinBonus) {
  randomSeed(13);
  WildBattle b;
  Fighter me, foe;
  battleFighter(me, 10, 3, false, 10, 10, 10);  // a weak Caterpie
  battleWildFighter(foe, 150, 70, false);       // Mewtwo
  b.begin(me, foe, 0);
  b.fight(0);
  uint32_t t = 0;
  while (!b.over() && t < 120000) b.tick(t += 10);
  CHECK_EQ(b.phase, BP_LOST);
  CHECK_EQ(b.myHP, 0.0);
  CHECK_EQ(b.trainingHits(), (uint16_t)0);
}

TEST(Battle, ClockRolloverIsHarmless) {
  randomSeed(17);
  // starts 3 s before millis() wraps
  uint32_t t0 = 0xFFFFFFFFu - 3000;
  WildBattle b;
  startBattle(b, t0);
  b.fight(t0);
  CHECK(b.tap(t0));
  uint32_t t = t0;
  for (int i = 0; i < 800; i++) b.tick(t += 10);  // 8 s, across the wrap
  CHECK(b.foeHP < b.foe.maxHP);
  CHECK(b.myHP < b.me.maxHP);  // its attacks kept coming
  CHECK(b.tap(t));
}
