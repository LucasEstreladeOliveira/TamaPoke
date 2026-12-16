// The SD card: finding saves, reading and writing them safely, and the app's
// own folder (tamapoke/: settings, write journal, save backups, portraits, sprites, maps).
#pragma once
#include <stddef.h>
#include <stdint.h>

#define MAX_SAVES 48

typedef struct {
    char path[256];
    char name[96];      // file name without the folder
    long size;
    // the game it belongs to, from the ROM's banner (see rom_banner)
    int has_icon;
    uint16_t icon[32 * 32];   // bit 15 = drawn
    char title[64];     // "Pokemon Black Version 2"; empty if no ROM was found
    char maker[32];     // "Nintendo"
} SaveFile;

typedef struct {
    char host[64];
    int port;
    char token[64];
    char save[256];     // the save picked last time
} Settings;

typedef struct {        // a write in progress (see "the DSi app" in server.py)
    char op[24];
    char save[256];
    uint32_t crc;       // CRC-32 of the file once written
    int written;        // 1 once the file was written and read back
} Journal;

int store_init(const char *root);   // root such as "sd:/" (NULL: pick one)
const char *store_root(void);

int saves_scan(SaveFile *out, int max);   // fills in each save's game too
// The icon and title of the game a save belongs to: the .nds (or .dsi) of the same
// name beside it, or one folder up from a saves/ folder (TWiLight Menu++). 1 if found.
int rom_banner(SaveFile *s);

uint8_t *file_load(const char *path, size_t *size);   // malloc'd
int file_crc(const char *path, uint32_t *crc, size_t *size);
// Write where `next` differs from `cur` (the file's current bytes), in place.
int file_write_changes(const char *path, const uint8_t *cur, const uint8_t *next, size_t n);
int file_write_all(const char *path, const void *data, size_t n);

// Copy of the save before a write, in tamapoke/backups (the last 10 kept).
int backup_save(const char *save_name, const uint8_t *data, size_t n);

int settings_load(Settings *s);
int settings_save(const Settings *s);

int journal_load(Journal *j);    // 1 if there is one
int journal_save(const Journal *j);
void journal_clear(void);

// Portrait cache: tamapoke/portraits/NNNN[s].bin
long portrait_load(int species, int shiny, void *buf, size_t n);   // bytes, -1 none
int portrait_store(int species, int shiny, const void *buf, size_t n);
// Sprite cache (the idle animation, as /api/ds/sprite sends it): tamapoke/sprites/NNNN[s].bin
long sprite_load(int species, int shiny, void *buf, size_t n);     // bytes, -1 none
int sprite_store(int species, int shiny, const void *buf, size_t n);
// The Pokédex's region maps (/api/ds/map): tamapoke/maps/<name>.bin
long map_load(const char *name, void *buf, size_t n);              // bytes, -1 none
int map_store(const char *name, const void *buf, size_t n);
