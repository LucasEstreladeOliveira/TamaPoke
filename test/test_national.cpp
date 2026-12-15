// Tests of the national Pokedex (Apple Watch build): the same pet.cpp compiled
// with -DTAMAPOKE_NATIONAL_DEX=1 against watch/Engine/dex_national.h.
// Built as its own binary (make national): the 151 suite includes dex.h directly.
#include "framework.h"
#include "shim/Arduino.h"
#include "../pet.h"
#include <set>

static bool sprited(int d) { return d >= 1 && d <= DEX_COUNT && (DEX_TBL[d].sprite & DEX_HAS_SPRITE); }

static void freshPet(Pet &p, int16_t starter) {
  mockNvsReset();
  mockSetMillis(0);
  p.begin();
  if (p.awaitingStarter()) p.chooseStarter(starter);
  p.eggTap();
  p.eggTap();
  p.eggTap();
}

TEST(national, counts) {
  CHECK_EQ(DEX_COUNT, 1025);
  int n = 0;
  for (int d = 1; d <= DEX_COUNT; d++) n += sprited(d);
  CHECK_EQ(n, DEX_OBTAINABLE);
  CHECK(DEX_OBTAINABLE > 900);
}

TEST(national, evolutions_only_lead_to_sprited_species_and_get_later) {
  for (int d = 1; d <= DEX_COUNT; d++) {
    const DexEntry &e = DEX_TBL[d];
    if (!sprited(d)) {
      CHECK_MSG(e.rarity == R_EVO && e.evolvesTo == 0, "species without sprite must be unreachable");
      continue;
    }
    if (e.evolvesTo) {
      CHECK_MSG(sprited(e.evolvesTo), "evolves into a species without sprite");
      CHECK_RANGE(e.evolveLevel, 2, 100);
      const DexEntry &n = DEX_TBL[e.evolvesTo];
      if (n.evolvesTo) CHECK_MSG(n.evolveLevel > e.evolveLevel, "a later stage must not evolve earlier");
    }
  }
  for (int i = 0; i < NUM_DEX_BRANCHES; i++) {
    CHECK(sprited(DEX_BRANCHES[i].from));
    CHECK(sprited(DEX_BRANCHES[i].to));
    CHECK(DEX_TBL[DEX_BRANCHES[i].from].evolvesTo != 0);
  }
}

// every species with a sprite can be raised: it hatches or evolves from one that does
TEST(national, every_sprited_species_is_obtainable) {
  std::set<int> reach;
  for (int d = 1; d <= DEX_COUNT; d++)
    if (sprited(d) && DEX_TBL[d].rarity != R_EVO) reach.insert(d);
  bool grew = true;
  while (grew) {
    grew = false;
    for (int d : std::set<int>(reach)) {
      if (DEX_TBL[d].evolvesTo && reach.insert(DEX_TBL[d].evolvesTo).second) grew = true;
      for (int i = 0; i < NUM_DEX_BRANCHES; i++)
        if (DEX_BRANCHES[i].from == d && reach.insert(DEX_BRANCHES[i].to).second) grew = true;
    }
  }
  CHECK_EQ((int)reach.size(), DEX_OBTAINABLE);
}

TEST(national, cross_generation_lines) {
  CHECK_EQ(DEX_TBL[172].evolvesTo, 25);    // Pichu -> Pikachu
  CHECK_EQ(DEX_TBL[25].rarity, R_EVO);     // Pikachu now comes from Pichu's egg
  CHECK_EQ(DEX_TBL[172].rarity, R_COMUN);  // with Pikachu's old rarity
  CHECK_EQ(DEX_TBL[42].evolvesTo, 169);    // Golbat -> Crobat
  CHECK_EQ(DEX_TBL[133].evolveLevel, 30);  // Eevee keeps its gen 1 level
  CHECK_EQ(DEX_TBL[1].evolveLevel, 16);
}

TEST(national, eggs_never_roll_unobtainable_species) {
  Pet p;
  freshPet(p, 4);
  // register a few so the starter rule is off and legendaries are possible
  for (int d = 1; d <= 30; d++)
    if (sprited(d)) p.dexReg[(d - 1) >> 3] |= 1 << ((d - 1) & 7);
  for (int i = 0; i < 3000; i++) {
    randomSeed(i * 2654435761u + 7);
    int16_t d = p.pickEggSpecies();
    CHECK_MSG(sprited(d), "egg species without sprite");
    CHECK_MSG(DEX_TBL[d].rarity != R_EVO, "egg rolled an evolution-only species");
  }
}

TEST(national, eevee_branches_to_a_missing_form) {
  Pet p;
  freshPet(p, 133);
  CHECK_EQ(p.speciesId, 133);
  for (int t = 0; t < NUM_DEX_BRANCHES; t++)  // register every branch but Sylveon
    if (DEX_BRANCHES[t].from == 133 && DEX_BRANCHES[t].to != 700)
      p.dexReg[(DEX_BRANCHES[t].to - 1) >> 3] |= 1 << ((DEX_BRANCHES[t].to - 1) & 7);
  p.ageMinutes = 40 * MINUTES_PER_LEVEL;
  p.fullness = p.joy = p.energy = p.hygiene = 90;
  CHECK(p.canEvolveNow());
  p.evolve();
  CHECK_EQ(p.speciesId, 700);
  CHECK(p.isRegistered(700));
}

TEST(national, high_dex_numbers_register_and_survive_a_reboot) {
  Pet p;
  freshPet(p, 1);
  p.dexReg[(1000 - 1) >> 3] |= 1 << ((1000 - 1) & 7);
  CHECK(p.isRegistered(1000));
  uint16_t before = p.registeredCount();
  p.rename("Tester");  // forces a save
  Pet q;
  mockSetMillis(0);
  q.begin();
  CHECK(q.isRegistered(1000));
  CHECK_EQ(q.registeredCount(), before);
}
