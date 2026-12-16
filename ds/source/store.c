#include "store.h"

#include <ctype.h>
#include <dirent.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <sys/stat.h>
#include <time.h>

#include "link.h"

#define MAX_BACKUPS 10

static char root[64] = "sd:/";

int store_init(const char *r)
{
    if (r)
        snprintf(root, sizeof(root), "%s", r);
    char p[128];
    snprintf(p, sizeof(p), "%stamapoke", root);
    mkdir(p, 0777);
    snprintf(p, sizeof(p), "%stamapoke/backups", root);
    mkdir(p, 0777);
    snprintf(p, sizeof(p), "%stamapoke/portraits", root);
    mkdir(p, 0777);
    snprintf(p, sizeof(p), "%stamapoke/sprites", root);
    mkdir(p, 0777);
    snprintf(p, sizeof(p), "%stamapoke/maps", root);
    mkdir(p, 0777);
    struct stat st;
    snprintf(p, sizeof(p), "%stamapoke", root);
    return stat(p, &st) == 0 ? 0 : -1;
}

const char *store_root(void)
{
    return root;
}

static int ends_with_sav(const char *name)
{
    size_t n = strlen(name);
    return n > 4 && strcasecmp(name + n - 4, ".sav") == 0;
}

static int skip_dir(const char *name)
{
    static const char *skip[] = { "_nds", "_gba", "private", "title", "shared1", "shared2", "sys", "tmp",
                                  "tamapoke", "photo", "DCIM", "System Volume Information", NULL };
    if (name[0] == '.')
        return 1;
    for (int i = 0; skip[i]; i++)
        if (strcasecmp(name, skip[i]) == 0)
            return 1;
    return 0;
}

static void scan(const char *dir, int depth, SaveFile *out, int max, int *n)
{
    DIR *d = opendir(dir);
    if (!d)
        return;
    struct dirent *e;
    while ((e = readdir(d)) && *n < max) {
        if (strcmp(e->d_name, ".") == 0 || strcmp(e->d_name, "..") == 0)
            continue;
        char path[512];
        size_t dl = strlen(dir);
        snprintf(path, sizeof(path), "%s%s%s", dir, dl && dir[dl - 1] == '/' ? "" : "/", e->d_name);
        struct stat st;
        if (stat(path, &st) != 0)
            continue;
        if (S_ISDIR(st.st_mode)) {
            if (depth < 4 && !skip_dir(e->d_name))
                scan(path, depth + 1, out, max, n);
        } else if (ends_with_sav(e->d_name) && st.st_size >= 0x80000 &&   // DS saves big enough for a Gen 5 game
                   strlen(path) < sizeof(out[0].path)) {
            SaveFile *s = &out[(*n)++];
            memcpy(s->path, path, strlen(path) + 1);
            snprintf(s->name, sizeof(s->name), "%s", e->d_name);
            s->size = (long)st.st_size;
        }
    }
    closedir(d);
}

static int has_word(const char *s, const char *w)
{
    size_t n = strlen(w);
    for (; *s; s++)
        if (strncasecmp(s, w, n) == 0)
            return 1;
    return 0;
}

static int save_rank(const SaveFile *s)
{
    return has_word(s->name, "boundless") ? 0 : has_word(s->name, "pokemon") || has_word(s->name, "black 2") ? 1 : 2;
}

static int cmp_saves(const void *a, const void *b)
{
    const SaveFile *x = a, *y = b;
    int d = save_rank(x) - save_rank(y);
    return d ? d : strcasecmp(x->name, y->name);
}

int saves_scan(SaveFile *out, int max)
{
    int n = 0;
    scan(root, 0, out, max, &n);
    qsort(out, (size_t)n, sizeof(*out), cmp_saves);
    for (int i = 0; i < n; i++)
        rom_banner(&out[i]);
    return n;
}

// A DS ROM's banner (GBATEK "DS Cartridge Icon/Title"): its offset is at 0x68 in
// the header; in it, a 32x32 4-bit icon in 8x8 tiles at 0x20, its 16 colours at
// 0x220 (colour 0 clear), and the English title at 0x340, in UTF-16 lines.
static int read_banner(const char *rom, SaveFile *s)
{
    FILE *f = fopen(rom, "rb");
    if (!f)
        return 0;
    uint8_t hdr[4], b[0x440];
    long off = -1;
    if (fseek(f, 0x68, SEEK_SET) == 0 && fread(hdr, 1, 4, f) == 4)
        off = (long)(hdr[0] | hdr[1] << 8 | hdr[2] << 16 | (uint32_t)hdr[3] << 24);
    int ok = off >= 0x200 && fseek(f, off, SEEK_SET) == 0 && fread(b, 1, sizeof(b), f) == sizeof(b);
    fclose(f);
    int version = b[0] | b[1] << 8;
    if (!ok || !(version == 1 || version == 2 || version == 3 || version == 0x103))
        return 0;
    uint16_t pal[16];
    for (int i = 0; i < 16; i++)
        pal[i] = (uint16_t)((b[0x220 + 2 * i] | b[0x221 + 2 * i] << 8) | 0x8000);
    for (int y = 0; y < 32; y++)
        for (int x = 0; x < 32; x++) {
            int tile = (y / 8) * 4 + x / 8;
            uint8_t v = b[0x20 + tile * 32 + (y % 8) * 4 + (x % 8) / 2];
            int ix = x & 1 ? v >> 4 : v & 15;
            s->icon[y * 32 + x] = ix ? pal[ix] : 0;
        }
    // the title's lines: the last is the maker; the rest are the name
    char lines[3][64] = { "", "", "" };
    int nl = 0;
    size_t len = 0;
    for (int i = 0; i < 128 && nl < 3; i++) {
        unsigned c = b[0x340 + 2 * i] | b[0x341 + 2 * i] << 8;
        if (c == 0)
            break;
        if (c == '\n') {
            if (len)
                nl++;
            len = 0;
            continue;
        }
        char ch = c >= 0x20 && c < 0x7f ? (char)c : c == 0xE9 || c == 0xC9 ? 'e' : 0;   // Pokémon -> Pokemon
        if (ch && len < sizeof(lines[0]) - 1) {
            lines[nl][len++] = ch;
            lines[nl][len] = '\0';
        }
    }
    if (len && nl < 3)
        nl++;
    s->title[0] = s->maker[0] = '\0';
    if (nl >= 2) {
        snprintf(s->maker, sizeof(s->maker), "%s", lines[nl - 1]);
        nl--;
    }
    for (int i = 0; i < nl; i++)
        snprintf(s->title + strlen(s->title), sizeof(s->title) - strlen(s->title), "%s%s", i ? " " : "", lines[i]);
    s->has_icon = 1;
    return 1;
}

int rom_banner(SaveFile *s)
{
    s->has_icon = 0;
    s->title[0] = s->maker[0] = '\0';
    char dir[256], base[128];
    snprintf(dir, sizeof(dir), "%s", s->path);
    char *slash = strrchr(dir, '/');
    if (!slash)
        return 0;
    *slash = '\0';
    snprintf(base, sizeof(base), "%s", slash + 1);
    size_t bl = strlen(base);
    if (bl > 4 && strcasecmp(base + bl - 4, ".sav") == 0)
        base[bl - 4] = '\0';
    // where the ROM may be: beside the save, or above its saves/ folder
    char up[256] = "";
    const char *last = strrchr(dir, '/');
    if (last && strcasecmp(last + 1, "saves") == 0) {
        snprintf(up, sizeof(up), "%.*s", (int)(last - dir), dir);
    }
    const char *dirs[2] = { up, dir };
    static const char *ext[3] = { ".nds", ".dsi", "" };   // "" for "Game.nds.sav"
    for (int d = 0; d < 2; d++) {
        if (!dirs[d][0])
            continue;
        for (int e = 0; e < 3; e++) {
            char rom[512];
            snprintf(rom, sizeof(rom), "%s/%s%s", dirs[d], base, ext[e]);
            size_t rl = strlen(rom);
            if (!ext[e][0] && !(rl > 4 && (strcasecmp(rom + rl - 4, ".nds") == 0 || strcasecmp(rom + rl - 4, ".dsi") == 0)))
                continue;
            if (read_banner(rom, s))
                return 1;
        }
    }
    return 0;
}

uint8_t *file_load(const char *path, size_t *size)
{
    FILE *f = fopen(path, "rb");
    if (!f)
        return NULL;
    fseek(f, 0, SEEK_END);
    long n = ftell(f);
    fseek(f, 0, SEEK_SET);
    uint8_t *buf = n > 0 ? malloc((size_t)n) : NULL;
    if (buf && fread(buf, 1, (size_t)n, f) != (size_t)n) {
        free(buf);
        buf = NULL;
    }
    fclose(f);
    if (buf)
        *size = (size_t)n;
    return buf;
}

int file_crc(const char *path, uint32_t *crc, size_t *size)
{
    FILE *f = fopen(path, "rb");
    if (!f)
        return -1;
    static uint8_t chunk[16384];
    uint32_t c = 0;
    size_t total = 0, k;
    while ((k = fread(chunk, 1, sizeof(chunk), f)) > 0) {
        c = crc32_update(c, chunk, k);
        total += k;
    }
    int err = ferror(f);
    fclose(f);
    if (err)
        return -1;
    *crc = c;
    *size = total;
    return 0;
}

int file_write_changes(const char *path, const uint8_t *cur, const uint8_t *next, size_t n)
{
    FILE *f = fopen(path, "r+b");
    if (!f)
        return -1;
    int ok = 1;
    const size_t step = 512;   // the card's sector: write whole sectors that changed
    for (size_t i = 0; i < n && ok; i += step) {
        size_t len = n - i < step ? n - i : step;
        if (memcmp(cur + i, next + i, len) == 0)
            continue;
        size_t j = i + len;   // extend over the following changed sectors
        while (j < n) {
            size_t l2 = n - j < step ? n - j : step;
            if (memcmp(cur + j, next + j, l2) == 0)
                break;
            j += l2;
        }
        ok = fseek(f, (long)i, SEEK_SET) == 0 && fwrite(next + i, 1, j - i, f) == j - i;
        i = j - step;
    }
    if (fflush(f) != 0)
        ok = 0;
    if (fclose(f) != 0)
        ok = 0;
    return ok ? 0 : -1;
}

int file_write_all(const char *path, const void *data, size_t n)
{
    FILE *f = fopen(path, "wb");
    if (!f)
        return -1;
    int ok = fwrite(data, 1, n, f) == n;
    if (fclose(f) != 0)
        ok = 0;
    return ok ? 0 : -1;
}

static int cmp_str(const void *a, const void *b)
{
    return strcmp(*(char *const *)a, *(char *const *)b);
}

int backup_save(const char *save_name, const uint8_t *data, size_t n)
{
    char stem[96], dir[128], path[256];
    snprintf(stem, sizeof(stem), "%s", save_name);
    char *dot = strrchr(stem, '.');
    if (dot)
        *dot = '\0';
    snprintf(dir, sizeof(dir), "%stamapoke/backups", root);
    time_t t = time(NULL);
    struct tm *tm = localtime(&t);
    char stamp[32] = "0";
    if (tm)
        strftime(stamp, sizeof(stamp), "%Y%m%d-%H%M%S", tm);
    snprintf(path, sizeof(path), "%s/%s %s.sav", dir, stem, stamp);
    for (int k = 2; k < 100; k++) {   // several writes in one second keep every backup
        struct stat st;
        if (stat(path, &st) != 0)
            break;
        snprintf(path, sizeof(path), "%s/%s %s-%d.sav", dir, stem, stamp, k);
    }
    if (file_write_all(path, data, n) != 0)
        return -1;

    // keep the newest MAX_BACKUPS of this save
    char *names[256];
    int count = 0;
    DIR *d = opendir(dir);
    if (d) {
        struct dirent *e;
        size_t sl = strlen(stem);
        while ((e = readdir(d)) && count < 256)
            if (strncmp(e->d_name, stem, sl) == 0 && e->d_name[sl] == ' ' && ends_with_sav(e->d_name))
                names[count++] = strdup(e->d_name);
        closedir(d);
    }
    qsort(names, (size_t)count, sizeof(char *), cmp_str);
    for (int i = 0; i < count; i++) {
        if (i < count - MAX_BACKUPS) {
            snprintf(path, sizeof(path), "%s/%s", dir, names[i]);
            remove(path);
        }
        free(names[i]);
    }
    return 0;
}

static void trim(char *s)
{
    size_t n = strlen(s);
    while (n && isspace((unsigned char)s[n - 1]))
        s[--n] = '\0';
    size_t i = 0;
    while (s[i] && isspace((unsigned char)s[i]))
        i++;
    memmove(s, s + i, strlen(s + i) + 1);
}

static void path_of(char *out, size_t n, const char *file)
{
    snprintf(out, n, "%stamapoke/%s", root, file);
}

int settings_load(Settings *s)
{
    memset(s, 0, sizeof(*s));
    s->port = 8642;
    char p[128], line[320];
    path_of(p, sizeof(p), "link.ini");
    FILE *f = fopen(p, "r");
    if (!f)
        return -1;
    while (fgets(line, sizeof(line), f)) {
        char *eq = strchr(line, '=');
        if (line[0] == '#' || !eq)
            continue;
        *eq = '\0';
        char *k = line, *v = eq + 1;
        trim(k);
        trim(v);
        if (strcmp(k, "host") == 0)
            snprintf(s->host, sizeof(s->host), "%s", v);
        else if (strcmp(k, "port") == 0)
            s->port = atoi(v) ? atoi(v) : 8642;
        else if (strcmp(k, "token") == 0)
            snprintf(s->token, sizeof(s->token), "%s", v);
        else if (strcmp(k, "save") == 0)
            snprintf(s->save, sizeof(s->save), "%s", v);
    }
    fclose(f);
    return 0;
}

int settings_save(const Settings *s)
{
    char p[128];
    path_of(p, sizeof(p), "link.ini");
    FILE *f = fopen(p, "w");
    if (!f)
        return -1;
    fprintf(f, "# TamaPoke Link for DSi: how to reach the Mac. Written by link/server.py --ds-setup.\n"
               "host=%s\nport=%d\ntoken=%s\nsave=%s\n", s->host, s->port, s->token, s->save);
    return fclose(f) == 0 ? 0 : -1;
}

int journal_load(Journal *j)
{
    memset(j, 0, sizeof(*j));
    char p[128], line[320];
    path_of(p, sizeof(p), "journal.txt");
    FILE *f = fopen(p, "r");
    if (!f)
        return 0;
    while (fgets(line, sizeof(line), f)) {
        char *eq = strchr(line, '=');
        if (!eq)
            continue;
        *eq = '\0';
        char *v = eq + 1;
        trim(v);
        if (strcmp(line, "op") == 0)
            snprintf(j->op, sizeof(j->op), "%s", v);
        else if (strcmp(line, "save") == 0)
            snprintf(j->save, sizeof(j->save), "%s", v);
        else if (strcmp(line, "crc") == 0)
            j->crc = (uint32_t)strtoul(v, NULL, 16);
        else if (strcmp(line, "written") == 0)
            j->written = atoi(v);
    }
    fclose(f);
    return j->op[0] != '\0';
}

int journal_save(const Journal *j)
{
    char p[128];
    path_of(p, sizeof(p), "journal.txt");
    FILE *f = fopen(p, "w");
    if (!f)
        return -1;
    fprintf(f, "op=%s\nsave=%s\ncrc=%08lx\nwritten=%d\n", j->op, j->save, (unsigned long)j->crc, j->written);
    return fclose(f) == 0 ? 0 : -1;
}

void journal_clear(void)
{
    char p[128];
    path_of(p, sizeof(p), "journal.txt");
    remove(p);
}

static void asset_path(char *out, size_t n, const char *kind, int species, int shiny)
{
    snprintf(out, n, "%stamapoke/%s/%04d%s.bin", root, kind, species, shiny ? "s" : "");
}

static long asset_load(const char *kind, int species, int shiny, void *buf, size_t n)
{
    char p[128];
    asset_path(p, sizeof(p), kind, species, shiny);
    FILE *f = fopen(p, "rb");
    if (!f)
        return -1;
    long k = (long)fread(buf, 1, n, f);
    fclose(f);
    return k;
}

static int asset_store(const char *kind, int species, int shiny, const void *buf, size_t n)
{
    char p[128];
    asset_path(p, sizeof(p), kind, species, shiny);
    return file_write_all(p, buf, n);
}

long portrait_load(int species, int shiny, void *buf, size_t n)
{
    return asset_load("portraits", species, shiny, buf, n);
}

int portrait_store(int species, int shiny, const void *buf, size_t n)
{
    return asset_store("portraits", species, shiny, buf, n);
}

long sprite_load(int species, int shiny, void *buf, size_t n)
{
    return asset_load("sprites", species, shiny, buf, n);
}

int sprite_store(int species, int shiny, const void *buf, size_t n)
{
    return asset_store("sprites", species, shiny, buf, n);
}

long map_load(const char *name, void *buf, size_t n)
{
    char p[128];
    snprintf(p, sizeof(p), "%stamapoke/maps/%s.bin", root, name);
    FILE *f = fopen(p, "rb");
    if (!f)
        return -1;
    long k = (long)fread(buf, 1, n, f);
    fclose(f);
    return k;
}

int map_store(const char *name, const void *buf, size_t n)
{
    char p[128];
    snprintf(p, sizeof(p), "%stamapoke/maps/%s.bin", root, name);
    return file_write_all(p, buf, n);
}
