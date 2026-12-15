// What the Mac sends the DSi app (see "the DSi app" in link/server.py): the
// save's party and boxes, the watch's team, Pokémon on their way either side,
// the activity log, and the patches of a change.
#pragma once
#include <stddef.h>
#include <stdint.h>

#define BOXES 24
#define BOX_SLOTS 30
#define MAX_TRANSIT 40
#define MAX_LOG 12

typedef struct {
    uint8_t used, shiny, egg, can_send;
    char gender;                     // 'M', 'F' or '-'
    short species;                   // national dex
    short level;
    char species_name[24];
    char nick[24];
    char reason[72];                 // why it can't go to the watch
    char nature[16];
    signed char nat_up, nat_down;    // stat index raised / lowered, -1 none
    char ability[24];
    char item[24];
    char ot[16];
    uint32_t exp;
    char moves[4][20];
    signed char move_type[4];        // 0 Normal ... 16 Dark, 17 Fairy; -1 not known
    uint8_t move_pp[4], move_max[4];
    uint8_t nmoves;
    short base[6], ivs[6], evs[6], stats[6];
} Mon;

typedef struct {
    short slot, species, level;
    uint8_t shiny, egg, from_save, recalled;
    char name[24], species_name[24];
} WatchMon;

typedef struct {
    char id[64];   // the watch's ids are "watch-" or "catch-" + a UUID (42 chars)
    char name[24], species_name[24];
    short species, level;
    uint8_t shiny, from_save, reserved;
} Transit;   // on its way to the watch (outbox) or back from it (inbox)

typedef struct {
    int ago;          // seconds
    char text[96];
} LogLine;

typedef struct {
    char session[16];
    char trainer[16], tid[8];
    Mon party[6];
    Mon boxes[BOXES][BOX_SLOTS];
    char box_names[BOXES][24];
    int watch_ago;    // seconds since the watch synced, -1 never
    WatchMon team[6];
    int nteam;
    Transit outbox[MAX_TRANSIT];
    int nout;
    Transit inbox[MAX_TRANSIT];
    int nin;
    LogLine log[MAX_LOG];
    int nlog;
} LinkState;

// What a response carries: the save view, the link view, or both.
#define LINK_SAVE 1
#define LINK_LINK 2

// Parse a response into st. 0 when it says OK (and *first, if given, points at
// the rest of its first line), else -1 with the Mac's message in err.
int link_parse(LinkState *st, char *text, int parts, const char **first, char *err, size_t errsz);

// Apply a prepared change to buf (a copy of the save): "OK op crc size n" then
// n "X off hex" lines. Checks the size and the CRC-32 of the result. Returns
// the number of patches, or -1 (err says why).
int link_apply(char *text, uint8_t *buf, size_t size, char *op, size_t opsz, uint32_t *crc, char *err, size_t errsz);

uint32_t crc32_update(uint32_t crc, const void *data, size_t n);
static inline uint32_t crc32_of(const void *data, size_t n) { return crc32_update(0, data, n); }

int box_count(const LinkState *st, int box);

// ---- the Pokédex (link/dex.py: from the hack's docs) --------------------------------

typedef struct {
    char k[8];                       // the docs' key, "447-0" (number-form)
    short dex;                       // national dex number, for art
    char name[34];
    signed char t1, t2;              // types, -1 none
    short stats[6];
    uint8_t found;                   // the docs say where to find it
} DexMon;

typedef struct {
    char ak[8], bk[8];
    short adex, bdex;
    char aname[34], bname[34];
    char how[56];                    // what it takes: "Lv 16", "High friendship, day"
} DexEvo;

typedef struct {
    char region;                     // 'U' Unova, 'J' Johto, '-' not on a map
    short x, y;                      // on that region's map
    char place[56];
    char detail[56];                 // "Grass 20%, Lv 2-3", "Lv 50, needs 6 badges"
    char phase[12];                  // Story, Post-game, Johto, or ""
    char note[160];                  // how to make it appear
} DexSpot;

#define DEX_EVOS 16
#define DEX_SPOTS 64

typedef struct {
    DexMon m;
    char abilities[64];              // "Steadfast|Inner Focus"
    char hidden[34];
    int nevo, nspot;
    DexEvo evo[DEX_EVOS];
    DexSpot spot[DEX_SPOTS];
} DexEntry;

// "OK n" then a D line per entry -> a malloc'd array in *out (n entries), or -1.
int dex_parse_list(char *text, DexMon **out, int *n, char *err, size_t errsz);
// "OK" then E, V and W lines -> *e, or -1.
int dex_parse_entry(char *text, DexEntry *e, char *err, size_t errsz);
