// Plain C interface between the SwiftUI app and the TamaPoke game logic
// (pet.cpp, the same file the ESP32 firmware runs). Swift sees only this header
// through the bridging header; everything Arduino-shaped stays on the C++ side.
#pragma once
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

enum { TP_CER_NONE = 0, TP_CER_FAREWELL, TP_CER_RUNAWAY, TP_CER_RELEASE };
enum { TP_MOOD_HAPPY = 0, TP_MOOD_SAD, TP_MOOD_EATING, TP_MOOD_SLEEPING };
enum { TP_RARITY_EVO = 0, TP_RARITY_COMMON, TP_RARITY_RARE, TP_RARITY_LEGENDARY };

typedef struct {
  int16_t species;      // national dex number, -1 = egg
  int16_t prevSpecies;  // during the evolution animation
  bool shiny;
  bool isEgg;
  uint8_t eggCracks;
  uint8_t eggRarity;
  int16_t eggSpecies;   // hidden: only for prefetching its sprite
  bool eggShiny;

  uint8_t fullness, joy, energy, hygiene, poops, weight;
  uint16_t level;
  uint32_t ageMinutes;
  uint8_t careMistakes;

  bool sleeping, eating, heart, evolving;
  float evolveT;
  uint8_t ceremony;
  float ceremonyT;
  uint8_t mood;

  bool wantEvolve, wantFarewell, canRunaway, awaitingStarter;

  uint16_t atk, def, spe;
  uint8_t trAtk, trDef, trSpe;
  uint8_t bond;
  uint16_t streak, bestStreak;
  uint16_t medals, totalMedals, newMedal;
  bool showMedal, showMilestone;
  uint16_t milestone;
  bool berryKnown;
  uint8_t favoriteBerry;  // 0 red, 1 blue, 2 green
  uint16_t gameHi, strHi;
  uint16_t registered;
  char nick[12];
  bool visitor;        // from a game save (TamaPoke Link): goes back instead of leaving
  uint8_t genes[3];    // atk, def, spe genes (90-110)
} TPState;

// the team: up to TP_MAX_SLOTS pets raised at once. Every call below that is
// about "the pet" acts on the active slot; time passes for all of them.
#define TP_MAX_SLOTS 6
int tp_slot_count(void);
int tp_active_slot(void);
void tp_set_active_slot(int slot);
int tp_add_slot(uint32_t unixTime);  // new egg in a new slot (made active); -1 if full or no partner yet
void tp_get_slot_state(int slot, TPState *out);
// a Pokemon from a game save joins the team at its own level (made active); -1 if full
int tp_add_visitor(int16_t dex, uint16_t level, bool shiny, const char *nick, uint32_t unixTime);
// a pet traded from another player: the app has written its keys into the next
// slot's namespace, without the player's things (Pokédex, streak, records). It
// joins the team (made active) and the Pokédex; -1 if full or it isn't a Pokémon.
int tp_add_traded(uint32_t unixTime);
// a pet leaves the team (sent to the PC); the ones after it move up. The last
// one left is replaced by a new egg instead.
void tp_remove_slot(int slot, uint32_t unixTime);
// free-form data kept with a slot (moves with it): the app stores a visitor's
// save record here. tp_slot_extra returns the full length (copies up to cap-1 + NUL).
void tp_slot_set_extra(int slot, const char *utf8);
size_t tp_slot_extra(int slot, char *buf, size_t cap);
// lifecycle
void tp_begin(void);
void tp_set_active(bool active);       // app on screen or not (millis() only runs while on)
void tp_update(void);                  // call often while active
void tp_sync_clock(uint32_t unixTime); // apply the time spent away and persist the clock
void tp_flush_save(void);
void tp_get_state(TPState *out);
void tp_set_sfx_handler(void (*handler)(uint8_t sfx));

// care (same actions as the board's touch buttons)
void tp_feed_berry(uint8_t color);
void tp_feed_candy(void);
void tp_play_result(uint16_t score);
uint8_t tp_train_strength(uint16_t hits);
void tp_toggle_sleep(void);
void tp_clean(void);
void tp_caress(void);
// The park: a teammate won what you tossed. berry >= 0: it eats that berry;
// -1: a toy, played with (like a caress: joy, bond). Any slot, not just the active one.
void tp_park_treat(int32_t slot, int8_t berry);
// A walk (the day's steps from HealthKit): what `thousands` thousand steps give
// the active pet; returns the minutes of age added (0 = not given: an egg or a
// ceremony, keep the steps for later). A berry it found on the way: it eats it.
uint16_t tp_walk(uint8_t thousands);
void tp_walk_berry(uint8_t color);
void tp_egg_tap(void);
void tp_choose_starter(int16_t dex);
void tp_rename(const char *utf8);

// decisions
void tp_evolve(void);
void tp_decline_evolve(void);
void tp_farewell(void);
void tp_decline_farewell(void);
void tp_runaway(void);
void tp_release(void);

// Pokedex table
int16_t tp_dex_count(void);
int16_t tp_dex_obtainable(void);
const char *tp_dex_name(int16_t dex);
bool tp_dex_registered(int16_t dex);
bool tp_dex_shiny_registered(int16_t dex);
uint16_t tp_dex_accent(int16_t dex);  // RGB565
uint8_t tp_dex_biome(int16_t dex);
uint8_t tp_dex_gen(int16_t dex);
uint8_t tp_dex_sprite_flags(int16_t dex);  // 1 = has sprite, 2 = has shiny sprite
uint8_t tp_dex_rarity(int16_t dex);
void tp_dex_base_stats(int16_t dex, uint8_t *hp, uint8_t *atk, uint8_t *def, uint8_t *spe);
// evolutions of `dex` (branches included); returns how many were written
int tp_dex_evolutions(int16_t dex, int16_t *out, int max);

#ifdef __cplusplus
}
#endif
