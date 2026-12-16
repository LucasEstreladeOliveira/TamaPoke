// TamaPoke Link for DSi: pick a save on the SD card, join the Wi-Fi, and manage
// it with TamaPoke Link on the Mac the way its page does: send Pokémon to the
// watch, bring them back, put the ones from the watch in a box.
//
// The Mac does the Pokémon work (link/server.py, "the DSi app"); this side
// shows it and writes the save: backup first, a journal around the write, then
// the file is read back and checked before the Mac records the move.

#include "app.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>

#include "gfx.h"
#include "link.h"
#include "net.h"
#include "plat.h"
#include "store.h"

// ---- look --------------------------------------------------------------------
// After the party screen of Pokémon Black and White: a dark navy room ruled with a
// grid, panels with their corners cut, a bright cyan rim and a blue fill with a
// lighter facet; the one you're on lights up sky blue. White letters with a dark
// shadow, green HP bars.

// the room
#define NIGHT RGB(0x10, 0x24, 0x3C)
#define NIGHT2 RGB(0x0A, 0x18, 0x2C)
#define GRID RGB(0x1C, 0x3A, 0x5A)
#define GRID_DOT RGB(0x2C, 0x54, 0x7C)
// panels: blue (most things), deep (name plates, headers), sky (the one you're on)
#define PAPER RGB(0x22, 0x58, 0x8E)
#define PAPER2 RGB(0x16, 0x3E, 0x6A)
#define SKY RGB(0x78, 0xCC, 0xF8)
#define SKY2 RGB(0x40, 0xA0, 0xE0)
#define SLATE RGB(0x16, 0x36, 0x5C)
#define SLATE2 RGB(0x0E, 0x26, 0x44)
#define RIM RGB(0x06, 0x10, 0x20)          // the dark edge round everything
#define CYAN RGB(0x58, 0xD0, 0xF8)         // a panel's rim
#define CYAN_D RGB(0x30, 0x88, 0xC0)       // the line inside it, and dividers
#define SLATE_LINE RGB(0x24, 0x5C, 0x8C)   // a deep panel's line
#define LINE CYAN_D
// text
#define INK RGB(0xFF, 0xFF, 0xFF)
#define INK_SH RGB(0x10, 0x20, 0x34)
#define CHALK INK
#define CHALK_SH INK_SH
#define MUTED RGB(0xA8, 0xCC, 0xEC)   // secondary text on a panel
#define FAINT RGB(0x88, 0xA8, 0xC8)   // secondary text on the room
#define DIM_CHALK RGB(0xB8, 0xD4, 0xF0)
// accents
#define CURSOR CYAN
#define BLUE RGB(0x58, 0xB8, 0xF8)
#define ACCENT RGB(0xF0, 0x58, 0x48)   // red: warnings
#define GOLD RGB(0xF8, 0xD0, 0x38)
#define PINK RGB(0xF8, 0x68, 0x70)
#define GOOD RGB(0x58, 0xD8, 0x58)
#define UPC RGB(0xFF, 0x88, 0x70)
#define DOWNC RGB(0x70, 0xC0, 0xFF)
#define WHITE RGB(255, 255, 255)
#define BLACK RGB(0, 0, 0)
#define BAR_BG RGB(0x18, 0x28, 0x38)

#define TAB_H 14

enum { LIGHT, DARKW };

// The room, drawn once and copied: rows y..y+h of the screen.
static px *room_px;

static void room(Screen *s, int y, int h)
{
    if (!room_px && (room_px = malloc(sizeof(px) * SW * SH)) != NULL) {
        Screen *tmp = (Screen *)room_px;   // a Screen is just its pixels
        vgrad(tmp, 0, 0, SW, SH, NIGHT, NIGHT2);
        for (int g = 11; g < SW; g += 26)
            fill(tmp, g, 0, 1, SH, GRID);
        for (int g = 7; g < SH; g += 26)
            fill(tmp, 0, g, SW, 1, GRID);
        for (int gx = 11; gx < SW; gx += 26)
            for (int gy = 7; gy < SH; gy += 26)
                fill(tmp, gx - 1, gy - 1, 3, 3, GRID_DOT);
    }
    if (y < 0) { h += y; y = 0; }
    if (y + h > SH) h = SH - y;
    if (h <= 0)
        return;
    if (room_px)
        memcpy(&s->p[y * SW], &room_px[y * SW], sizeof(px) * SW * h);
    else
        fill(s, 0, y, SW, h, NIGHT);
}

// A panel, blue or deep; `selected` lights it up sky blue.
static void win(Screen *s, int x, int y, int w, int h, int tone, int selected)
{
    if (selected)
        plate(s, x, y, w, h, SKY, SKY2, RIM, WHITE, RGB(0x98, 0xE0, 0xFF));
    else if (tone == LIGHT)
        plate(s, x, y, w, h, PAPER, PAPER2, RIM, CYAN, CYAN_D);
    else
        plate(s, x, y, w, h, SLATE, SLATE2, RIM, CYAN_D, SLATE_LINE);
}

// An empty place for something (a party slot with nobody in it).
static void hollow(Screen *s, int x, int y, int w, int h)
{
    blend_fill(s, x + 3, y + 3, w - 6, h - 6, RIM, 6);
    plate_outline(s, x, y, w, h, SLATE_LINE);
}

// White letters with a dark shadow, as everything is written.
static int ink(Screen *s, int x, int y, const char *str, int scale)
{
    return text_sh(s, x, y, str, INK, INK_SH, scale);
}

static int chalk(Screen *s, int x, int y, const char *str, int scale)
{
    return text_sh(s, x, y, str, CHALK, CHALK_SH, scale);
}

static int ink_fit(Screen *s, int x, int y, const char *str, int scale, int max_w)
{
    return text_fit_sh(s, x, y, str, INK, INK_SH, scale, max_w);
}

static int chalk_fit(Screen *s, int x, int y, const char *str, int scale, int max_w)
{
    return text_fit_sh(s, x, y, str, CHALK, CHALK_SH, scale, max_w);
}

// A section's title: a deep band with a cyan rule under it, a coloured tab at its
// start and stripes at its end; `right` (if any) before the stripes.
static void band(Screen *s, int x, int y, int w, int h, const char *title, px tint, const char *right)
{
    vgrad(s, x, y, w, h, SLATE, SLATE2);
    fill(s, x, y, w, 1, SLATE_LINE);
    fill(s, x, y + h - 2, w, 1, CYAN);
    fill(s, x, y + h - 1, w, 1, RIM);
    for (int j = 0; j < h - 2; j++)   // the tab, slanting in
        fill(s, x, y + j, 8 - j * 4 / (h - 2), 1, tint);
    stripes(s, x + w - 26, y + 1, 24, h - 3, SLATE_LINE, 5, 2);
    int ty = y + (h - 9) / 2;
    int tx = chalk(s, x + 12, ty, title, 1);
    if (right)
        text_fit(s, x + w - 30 - text_w(right, 1), ty, right, DIM_CHALK, 1, x + w - 30 - tx - 8);
}

// A small label in a coloured pill.
static int tag(Screen *s, int x, int y, const char *str, px c)
{
    int w = text_w(str, 1) + 6;
    panel(s, x, y, w, 10, 2, c, c);
    text(s, x + 3, y + 1, str, RIM, 1);
    return x + w;
}

// The games' "HP" label: yellow letters on a dark pill.
static int hp_label(Screen *s, int x, int y)
{
    panel(s, x, y, 15, 7, 1, RIM, RIM);
    // a 3x5 "HP", drawn by hand: the font's letters are too tall for the pill
    static const char *HP[5] = { "#.#.##.", "#.#.#.#", "###.##.", "#.#.#..", "#.#.#.." };
    for (int j = 0; j < 5; j++)
        for (int i = 0; i < 7; i++)
            if (HP[j][i] == '#')
                fill(s, x + 4 + i, y + 1 + j, 1, 1, GOLD);
    return x + 15;
}

// An HP-style bar: a dark frame holding a two-tone fill, green, yellow then red as
// it empties, or `c` when given.
static void hp_bar(Screen *s, int x, int y, int w, int h, int num, int den, px c)
{
    if (den <= 0)
        den = 1;
    if (num < 0)
        num = 0;
    if (num > den)
        num = den;
    panel(s, x, y, w, h, 1, RIM, RIM);
    fill(s, x + 1, y + 1, w - 2, h - 2, BAR_BG);
    int fw = (w - 2) * num / den;
    px f, shine;
    if (c) {
        f = c;
        shine = mix(c, WHITE, 7, 16);
    } else if (num * 2 > den) {
        f = RGB(0x38, 0xC8, 0x48), shine = RGB(0x80, 0xF8, 0x78);
    } else if (num * 5 > den) {
        f = RGB(0xE8, 0xB0, 0x20), shine = RGB(0xF8, 0xE0, 0x70);
    } else {
        f = RGB(0xE0, 0x48, 0x30), shine = RGB(0xF8, 0x90, 0x78);
    }
    if (fw > 0) {
        int sh = (h - 2) * 45 / 100;
        fill(s, x + 1, y + 1, fw, h - 2, f);
        fill(s, x + 1, y + 1, fw, sh < 1 ? 1 : sh, shine);
    }
}

// A short command (OK, Cancel): a light window with a coloured stripe and its name.
static void command(Screen *s, int x, int y, int w, int h, const char *label, px tint, int selected)
{
    win(s, x, y, w, h, LIGHT, selected);
    fill(s, x + 9, y + 5, 3, h - 10, tint);
    ink_fit(s, x + 16, y + (h - 8) / 2, label, 1, w - 22);
}
#define SMALL 28          // box icons (server.py PORTRAIT_SMALL)
#define BIG 40            // details, shown twice as big
#define PORT_BYTES ((SMALL * SMALL + BIG * BIG) * 2)

enum { TAB_PARTY, TAB_BOXES, TAB_WATCH, TAB_MOVING, TAB_LOG, TAB_DEX, NTABS };
static const char *TAB_NAMES[NTABS] = { "PARTY", "BOXES", "WATCH", "MOVING", "LOG", "DEX" };
static const char *STAT_NAMES[6] = { "HP", "Atk", "Def", "SpA", "SpD", "Spe" };

enum { S_PICK, S_WIFI, S_MAIN, S_ERROR, S_ADDR };

enum { M_NONE, M_CONFIRM, M_INFO, M_MENU };
enum { A_NONE, A_SEND, A_CANCEL, A_DEPOSIT, A_DEPOSIT_ALL, A_RECALL, A_UNRECALL, A_MENU, A_ERROR };
enum { E_RETRY, E_ADDR, E_PICK, E_EXIT };

typedef struct {
    int kind, action, sel, nopt;
    char title[80], body[240];
    const char *opts[5];
    char arg[128];
    int iarg;
} Modal;

// ---- state -------------------------------------------------------------------

static int state = S_PICK, quit;
static Settings cfg;
static SaveFile saves[MAX_SAVES];
static int nsaves, pick_sel, pick_top;
#define PICK_ROW 44   // the save list: rows, and how many show
#define PICK_ROWS 4

static LinkState *st;
static uint8_t *save_buf;
static size_t save_size;
static char save_path[256], save_name[96];
static int connected, need_reopen;

static int tab = TAB_PARTY, sel_party, box, sel_box, sel_watch, sel_moving, log_top;
static Modal modal;
static char toast_msg[160];
static px toast_col;
static uint32_t toast_until, last_refresh, frame_no;

static char err_title[64], err_text[360];
static int err_opts[4], nerr_opts, err_sel;

static char addr_buf[64];
static int addr_sel;

static int dirty = 1;

// ---- small helpers -------------------------------------------------------------

static void toast(const char *msg, px c)
{
    snprintf(toast_msg, sizeof(toast_msg), "%s", msg);
    toast_col = c;
    toast_until = plat_ms() + 3500;
    dirty = 1;
}

static void ago(char *out, size_t n, int s)
{
    if (s < 0)
        snprintf(out, n, "never");
    else if (s < 60)
        snprintf(out, n, "just now");
    else if (s < 3600)
        snprintf(out, n, "%d min ago", s / 60);
    else if (s < 86400)
        snprintf(out, n, "%d h ago", s / 3600);
    else
        snprintf(out, n, "%d d ago", s / 86400);
}

static const char *gender_glyph(char g)
{
    return g == 'M' ? "\x0b" : g == 'F' ? "\x0c" : "";
}

// ---- portraits (SpriteCollab, through the Mac; cached on the card) -----------------

typedef struct {
    short species;
    uint8_t shiny, state;    // state: 0 free, 1 loaded, 2 there is none
    uint32_t used;
    uint16_t small[SMALL * SMALL];
    uint16_t big[BIG * BIG];
} Portrait;

#define NPORT 72
static Portrait *ports;
static uint32_t port_clock;
static short want[24][2];
static int nwant;

static Portrait *portrait(int species, int shiny)
{
    if (species <= 0 || !ports)
        return NULL;
    for (int i = 0; i < NPORT; i++) {
        Portrait *p = &ports[i];
        if (p->state && p->species == species && p->shiny == shiny) {
            p->used = ++port_clock;
            return p->state == 1 ? p : NULL;
        }
    }
    for (int i = 0; i < nwant; i++)
        if (want[i][0] == species && want[i][1] == shiny)
            return NULL;
    if (nwant < 24) {
        want[nwant][0] = (short)species;
        want[nwant][1] = (short)shiny;
        nwant++;
    }
    return NULL;
}

static void portrait_put(int species, int shiny, const uint8_t *data, long n)
{
    Portrait *slot = &ports[0];
    for (int i = 0; i < NPORT; i++) {
        if (!ports[i].state) {
            slot = &ports[i];
            break;
        }
        if (ports[i].used < slot->used)
            slot = &ports[i];
    }
    slot->species = (short)species;
    slot->shiny = (uint8_t)shiny;
    slot->used = ++port_clock;
    slot->state = n == PORT_BYTES ? 1 : 2;
    if (slot->state == 1) {
        memcpy(slot->small, data, sizeof(slot->small));
        memcpy(slot->big, data + sizeof(slot->small), sizeof(slot->big));
    }
}

static int post(const char *path, const void *body, size_t n, char **resp, size_t *len, const char *progress_msg);

// Load one wanted portrait: from the card, or else from the Mac. 1 if it changed the screen.
static int pump_portraits(void)
{
    static uint8_t buf[PORT_BYTES];
    if (!nwant || !ports)
        return 0;
    int species = want[0][0], shiny = want[0][1];
    memmove(want, want + 1, sizeof(want[0]) * (size_t)--nwant);
    long n = portrait_load(species, shiny, buf, sizeof(buf));
    if (n < 0) {
        if (!connected)
            return 0;
        char path[64], *resp;
        size_t len;
        snprintf(path, sizeof(path), "/api/ds/portrait?n=%d&shiny=%d", species, shiny);
        int r = post(path, NULL, 0, &resp, &len, NULL);
        if (r != 200) {
            if (r > 0)
                free(resp);
            portrait_put(species, shiny, buf, 0);   // none for now; try again next session
            return 1;
        }
        n = (long)len;
        if (len == PORT_BYTES || len == 0) {
            memcpy(buf, resp, len);
            portrait_store(species, shiny, buf, len);
        }
        free(resp);
    }
    portrait_put(species, shiny, buf, n);
    return 1;
}

// ---- sprites (SpriteCollab's idle animation, the watch's sprites) -----------------
// For the bottom screen's lists. The Mac crops them to at most 32x32 (/api/ds/sprite).

#define SPR_MAX 32
#define SPR_FRAMES 16
#define SPR_BYTES (4 + SPR_FRAMES + 1 + SPR_FRAMES * SPR_MAX * SPR_MAX * 2)
#define NSPR 64

typedef struct {
    short species;
    uint8_t shiny, state;            // 0 free, 1 loaded, 2 there is none
    uint8_t w, h, n;
    uint8_t dur[SPR_FRAMES];         // 1/60 s per frame
    uint16_t total;
    uint32_t used;
    uint16_t *pix;                   // n frames of w x h
} Sprite;

static Sprite *sprs;
static uint32_t spr_clock;
static short spr_want[32][2];
static int nspr_want;

// 1 = drawn from `*out`, 2 = SpriteCollab has none, 0 = not here yet (asked for)
static int sprite_get(int species, int shiny, Sprite **out)
{
    *out = NULL;
    if (species <= 0 || !sprs)
        return 2;
    for (int i = 0; i < NSPR; i++) {
        Sprite *p = &sprs[i];
        if (p->state && p->species == species && p->shiny == shiny) {
            p->used = ++spr_clock;
            *out = p;
            return p->state;
        }
    }
    for (int i = 0; i < nspr_want; i++)
        if (spr_want[i][0] == species && spr_want[i][1] == shiny)
            return 0;
    if (nspr_want < 32) {
        spr_want[nspr_want][0] = (short)species;
        spr_want[nspr_want][1] = (short)shiny;
        nspr_want++;
    }
    return 0;
}

static void sprite_put(int species, int shiny, const uint8_t *d, long n)
{
    Sprite *slot = &sprs[0];
    for (int i = 0; i < NSPR; i++) {
        if (!sprs[i].state) {
            slot = &sprs[i];
            break;
        }
        if (sprs[i].used < slot->used)
            slot = &sprs[i];
    }
    free(slot->pix);
    memset(slot, 0, sizeof(*slot));
    slot->species = (short)species;
    slot->shiny = (uint8_t)shiny;
    slot->used = ++spr_clock;
    slot->state = 2;
    if (n < 4 || d[0] != 'S')
        return;
    int w = d[1], h = d[2], k = d[3];
    long head = 4 + k + ((4 + k) % 2);
    if (!w || !h || !k || w > SPR_MAX || h > SPR_MAX || k > SPR_FRAMES || n != head + (long)k * w * h * 2)
        return;
    slot->pix = malloc((size_t)k * w * h * 2);
    if (!slot->pix)
        return;
    memcpy(slot->pix, d + head, (size_t)k * w * h * 2);
    memcpy(slot->dur, d + 4, (size_t)k);
    for (int i = 0; i < k; i++)
        slot->total = (uint16_t)(slot->total + slot->dur[i]);
    slot->w = (uint8_t)w;
    slot->h = (uint8_t)h;
    slot->n = (uint8_t)k;
    slot->state = 1;
}

// Load one wanted sprite: from the card, or else from the Mac. 1 if it changed the screen.
static int pump_sprites(void)
{
    static uint8_t buf[SPR_BYTES];
    if (!nspr_want || !sprs)
        return 0;
    int species = spr_want[0][0], shiny = spr_want[0][1];
    memmove(spr_want, spr_want + 1, sizeof(spr_want[0]) * (size_t)--nspr_want);
    long n = sprite_load(species, shiny, buf, sizeof(buf));
    if (n < 0) {
        if (!connected)
            return 0;
        char path[64], *resp;
        size_t len;
        snprintf(path, sizeof(path), "/api/ds/sprite?n=%d&shiny=%d", species, shiny);
        int r = post(path, NULL, 0, &resp, &len, NULL);
        if (r != 200 || len > sizeof(buf)) {
            if (r > 0)
                free(resp);
            sprite_put(species, shiny, buf, 0);   // none for now; try again next session
            return 1;
        }
        n = (long)len;
        memcpy(buf, resp, len);
        sprite_store(species, shiny, buf, len);
        free(resp);
    }
    sprite_put(species, shiny, buf, n);
    return 1;
}

static void draw_small(Screen *s, int x, int y, int species, int shiny, const char *name);

// A Pokémon standing on (cx, foot): its sprite, animated; its portrait when there's no sprite.
static void draw_mon(Screen *s, int cx, int foot, int species, int shiny, const char *name)
{
    Sprite *sp;
    int k = sprite_get(species, shiny, &sp);
    if (k == 2) {
        draw_small(s, cx - SMALL / 2, foot - SMALL, species, shiny, name);
        return;
    }
    if (k != 1)
        return;   // on its way
    // a soft shadow at its feet
    blend_fill(s, cx - sp->w / 3, foot - 2, sp->w * 2 / 3, 2, BLACK, 3);
    uint32_t t = (plat_ms() * 60 / 1000 + (uint32_t)species * 13u) % (sp->total ? sp->total : 1);
    int f = 0;
    while (f < sp->n - 1 && t >= sp->dur[f])
        t -= sp->dur[f++];
    blit(s, cx - sp->w / 2, foot - sp->h, sp->pix + (size_t)f * sp->w * sp->h, sp->w, sp->h, 1);
}

static void initials(Screen *s, int x, int y, int size, const char *name)
{
    panel(s, x, y, size, size, 2, SLATE2, LINE);
    char two[3] = { name[0], name[0] ? name[1] : 0, 0 };
    text_center(s, x + size / 2, y + size / 2 - (size >= 60 ? 8 : 4), two, MUTED, size >= 60 ? 2 : 1);
}

static void draw_small(Screen *s, int x, int y, int species, int shiny, const char *name)
{
    Portrait *p = portrait(species, shiny);
    if (p)
        blit(s, x, y, p->small, SMALL, SMALL, 1);
    else
        initials(s, x, y, SMALL, name);
}

static void draw_big(Screen *s, int x, int y, int scale, int species, int shiny, const char *name)
{
    Portrait *p = portrait(species, shiny);
    if (p)
        blit(s, x, y, p->big, BIG, BIG, scale);
    else
        initials(s, x, y, BIG * scale, name);
}

static void draw_egg(Screen *s, int x, int y, int size)
{
    panel(s, x, y, size, size, 2, SLATE2, LINE);
    int w = size * 9 / 16, h = size * 11 / 16;
    int ex = x + (size - w) / 2, ey = y + (size - h) / 2 + 1;
    panel(s, ex, ey, w, h, 3, RGB(250, 246, 226), RGB(190, 176, 120));
    fill(s, ex + w / 4, ey + h / 3, w / 5, h / 6, RGB(140, 200, 120));
    fill(s, ex + w * 3 / 5, ey + h * 3 / 5, w / 6, h / 7, RGB(140, 200, 120));
}

// ---- talking to the Mac ------------------------------------------------------------

static const char *busy_msg;
static int busy_pct = -1;
static uint32_t busy_drawn;

static void render(void);

static void busy(const char *msg, int pct)
{
    busy_msg = msg;
    busy_pct = pct;
    render();
    Screen *s = &scr_bot;
    blend_fill(s, 0, 0, SW, SH, NIGHT, 10);
    win(s, 24, 66, 208, 60, LIGHT, 0);
    text_wrap_sh(s, 36, 76, 184, msg, INK, INK_SH, 10);
    if (pct >= 0) {
        hp_bar(s, 36, 104, 184, 9, pct > 100 ? 100 : pct, 100, BLUE);
    } else {
        // a little stepping dot, so it doesn't look stuck
        int k = (int)(plat_ms() / 200 % 6);
        for (int i = 0; i < 6; i++)
            panel(s, 106 + i * 8, 107, 5, 5, 1, i == k ? CURSOR : SLATE_LINE, i == k ? CURSOR : SLATE_LINE);
    }
    plat_present();
    busy_drawn = plat_ms();
    dirty = 1;
}

static void on_progress(void *ctx, size_t done, size_t total, int sending)
{
    (void)sending;
    if (plat_ms() - busy_drawn < 120 || !total)
        return;
    busy((const char *)ctx, (int)(done * 100 / total));
}

static int post(const char *path, const void *body, size_t n, char **resp, size_t *len, const char *progress_msg)
{
    return http_post(cfg.host, cfg.port, path, cfg.token, body, n, resp, len,
                     progress_msg ? on_progress : NULL, (void *)progress_msg);
}

static void show_error(const char *title, const char *msg, int retry, int addr)
{
    snprintf(err_title, sizeof(err_title), "%s", title);
    snprintf(err_text, sizeof(err_text), "%s", msg);
    if (err_text[0] >= 'a' && err_text[0] <= 'z')
        err_text[0] = (char)(err_text[0] - 'a' + 'A');
    nerr_opts = 0;
    if (retry)
        err_opts[nerr_opts++] = E_RETRY;
    if (addr)
        err_opts[nerr_opts++] = E_ADDR;
    err_opts[nerr_opts++] = E_PICK;
    err_opts[nerr_opts++] = E_EXIT;
    err_sel = 0;
    state = S_ERROR;
    connected = 0;
    dirty = 1;
}

// Network failure or the Mac's own message, as one line for the screen.
static void describe_failure(int r, char *resp, char *out, size_t n)
{
    if (r < 0)
        snprintf(out, n, "%s", net_error(r));
    else if (resp && strncmp(resp, "ERR\t", 4) == 0) {
        snprintf(out, n, "%s", resp + 4);
        char *nl = strchr(out, '\n');
        if (nl)
            *nl = '\0';
    } else
        snprintf(out, n, "The Mac answered %d.", r);
}

// Settle a change the app was writing last time, so nothing is lost or doubled.
static int settle_journal(void)
{
    Journal j;
    if (!journal_load(&j))
        return 0;
    int written = j.written;
    uint32_t crc;
    size_t size;
    if (!written && file_crc(j.save, &crc, &size) == 0 && crc == j.crc)
        written = 1;
    char path[96], *resp = NULL;
    size_t len;
    snprintf(path, sizeof(path), "/api/ds/settle?op=%s&written=%d", j.op, written);
    busy("Finishing the last change...", -1);
    int r = post(path, NULL, 0, &resp, &len, NULL);
    if (r > 0)
        free(resp);
    if (r == 200) {
        journal_clear();
        return 0;
    }
    return r < 0 ? r : -1;
}

// Join the Mac: settle, find it, send the save. 0 when the main screens can show.
static int connect_flow(void)
{
    char *resp = NULL, msg[240];
    size_t len;
    int r;
    connected = 0;
    if (!cfg.token[0]) {
        show_error("Not set up yet",
                   "Put this SD card in your Mac and run:\n  python3 link/server.py --ds-setup\n"
                   "It tells the DSi app where the Mac is. Then put the card back and try again.", 1, 0);
        return -1;
    }
    if (settle_journal() < 0) {
        show_error("Can't reach the Mac", "The last change needs the Mac to finish. Is TamaPoke Link running?", 1, 1);
        return -1;
    }
    busy("Looking for TamaPoke Link on your Mac...", -1);
    r = cfg.host[0] ? post("/api/ds/hello", NULL, 0, &resp, &len, NULL) : NET_EADDR;
    if (r == NET_ECONNECT || r == NET_ETIMEOUT || r == NET_EADDR) {
        // the Mac's address may have changed: ask the network
        char ip[40];
        int port = 0;
        busy("Looking for the Mac on the Wi-Fi...", -1);
        if (net_discover(cfg.port ? cfg.port : 8642, ip, sizeof(ip), &port) == 0) {
            snprintf(cfg.host, sizeof(cfg.host), "%s", ip);
            cfg.port = port;
            settings_save(&cfg);
            r = post("/api/ds/hello", NULL, 0, &resp, &len, NULL);
        }
    }
    if (r != 200) {
        describe_failure(r, resp, msg, sizeof(msg));
        if (r > 0)
            free(resp);
        if (r == 401)
            show_error("The Mac doesn't know this DSi",
                       "Put the SD card in your Mac and run python3 link/server.py --ds-setup again.", 1, 0);
        else {
            char full[360];
            snprintf(full, sizeof(full), "%s\n\nMac address: %s:%d", msg, cfg.host[0] ? cfg.host : "(none)", cfg.port);
            show_error("Can't reach the Mac", full, 1, 1);
        }
        return -1;
    }
    free(resp);

    busy("Reading the save from the SD card...", -1);
    free(save_buf);
    save_buf = file_load(save_path, &save_size);
    if (!save_buf) {
        show_error("Can't read the save", save_path, 1, 0);
        return -1;
    }
    char name[200], path[256];
    url_encode(name, sizeof(name), save_name);
    snprintf(path, sizeof(path), "/api/ds/open?name=%s", name);
    r = post(path, save_buf, save_size, &resp, &len, "Sending the save to the Mac...");
    const char *first = NULL;
    if (r != 200 || link_parse(st, resp, LINK_SAVE | LINK_LINK, &first, msg, sizeof(msg)) != 0) {
        if (r != 200)
            describe_failure(r, resp, msg, sizeof(msg));
        if (r > 0)
            free(resp);
        show_error(r < 0 ? "Can't reach the Mac" : "The Mac can't use this save", msg, r < 0, r < 0);
        return -1;
    }
    snprintf(st->session, sizeof(st->session), "%s", first ? first : "");
    free(resp);
    connected = 1;
    need_reopen = 0;
    last_refresh = plat_ms();
    snprintf(cfg.save, sizeof(cfg.save), "%s", save_path);
    settings_save(&cfg);
    state = S_MAIN;
    dirty = 1;
    return 0;
}

static void refresh_link(int quiet)
{
    if (need_reopen) {
        connect_flow();
        return;
    }
    char path[64], *resp = NULL, msg[160];
    size_t len;
    snprintf(path, sizeof(path), "/api/ds/link?s=%s", st->session);
    int r = post(path, NULL, 0, &resp, &len, NULL);
    if (r == 200 && link_parse(st, resp, LINK_LINK, NULL, msg, sizeof(msg)) == 0) {
        if (!quiet)
            toast("Up to date", GOOD);
    } else if (!quiet) {
        describe_failure(r, resp, msg, sizeof(msg));
        toast(msg, ACCENT);
    }
    if (r > 0)
        free(resp);
    last_refresh = plat_ms();
    dirty = 1;
}

static void info(const char *title, const char *body)
{
    memset(&modal, 0, sizeof(modal));
    modal.kind = M_INFO;
    snprintf(modal.title, sizeof(modal.title), "%s", title);
    snprintf(modal.body, sizeof(modal.body), "%s", body);
    modal.opts[0] = "OK";
    modal.nopt = 1;
    dirty = 1;
}

static void confirm(int action, const char *title, const char *body, const char *yes, const char *arg, int iarg)
{
    memset(&modal, 0, sizeof(modal));
    modal.kind = M_CONFIRM;
    modal.action = action;
    snprintf(modal.title, sizeof(modal.title), "%s", title);
    snprintf(modal.body, sizeof(modal.body), "%s", body);
    snprintf(modal.arg, sizeof(modal.arg), "%s", arg ? arg : "");
    modal.iarg = iarg;
    modal.opts[0] = yes;
    modal.opts[1] = "Cancel";
    modal.nopt = 2;
    dirty = 1;
}

// A change to the save: the Mac prepares it, the DSi writes it, the Mac records it.
static void do_change(const char *query, const char *done_msg)
{
    char path[200], *resp = NULL, err[200], op[24];
    size_t len;
    uint32_t crc;
    for (int attempt = 0; attempt < 2; attempt++) {
        if (need_reopen && connect_flow() != 0)
            return;
        busy("Asking the Mac...", -1);
        snprintf(path, sizeof(path), "/api/ds/prepare?s=%s&%s", st->session, query);
        int r = post(path, NULL, 0, &resp, &len, NULL);
        if (r < 0) {
            toast(net_error(r), ACCENT);
            return;
        }
        uint8_t *next = malloc(save_size);
        if (!next) {
            free(resp);
            toast("Out of memory.", ACCENT);
            return;
        }
        memcpy(next, save_buf, save_size);
        int n = link_apply(resp, next, save_size, op, sizeof(op), &crc, err, sizeof(err));
        free(resp);
        if (n < 0) {
            free(next);
            if (strncmp(err, "SESSION", 7) == 0 && attempt == 0) {
                need_reopen = 1;   // the Mac restarted: send the save again, then retry
                continue;
            }
            info("Not done", err);
            return;
        }

        busy("Backing up the save on the SD card...", -1);
        Journal j;
        memset(&j, 0, sizeof(j));
        snprintf(j.op, sizeof(j.op), "%s", op);
        snprintf(j.save, sizeof(j.save), "%s", save_path);
        j.crc = crc;
        if (backup_save(save_name, save_buf, save_size) != 0 || journal_save(&j) != 0) {
            free(next);
            snprintf(path, sizeof(path), "/api/ds/abort?op=%s", op);
            if (post(path, NULL, 0, &resp, &len, NULL) > 0)
                free(resp);
            info("Not done", "Couldn't write the backup to the SD card (is it full or locked?). The save wasn't touched.");
            return;
        }

        busy("Writing the save. Don't turn off the DSi...", -1);
        uint32_t got = 0;
        size_t size = 0;
        if (file_write_changes(save_path, save_buf, next, save_size) != 0 ||
            file_crc(save_path, &got, &size) != 0 || got != crc || size != save_size) {
            file_write_all(save_path, save_buf, save_size);   // put it back as it was
            journal_clear();
            free(next);
            snprintf(path, sizeof(path), "/api/ds/abort?op=%s", op);
            if (post(path, NULL, 0, &resp, &len, NULL) > 0)
                free(resp);
            info("Not done", "The save didn't read back right after writing, so it was put back as it was "
                             "(a backup is in tamapoke/backups).");
            return;
        }
        j.written = 1;
        journal_save(&j);
        free(save_buf);
        save_buf = next;

        busy("Telling the Mac...", -1);
        snprintf(path, sizeof(path), "/api/ds/commit?s=%s&op=%s", st->session, op);
        r = post(path, NULL, 0, &resp, &len, NULL);
        if (r == 200 && link_parse(st, resp, LINK_SAVE | LINK_LINK, NULL, err, sizeof(err)) == 0) {
            journal_clear();
            toast(done_msg, GOOD);
        } else {
            need_reopen = 1;   // the journal settles it when the app talks to the Mac again
            toast("Saved on the DSi. The Mac hears about it when you reconnect (SELECT).", GOLD);
        }
        if (r > 0)
            free(resp);
        dirty = 1;
        return;
    }
}

static void do_recall(int slot, int cancel)
{
    char path[96], *resp = NULL, msg[160];
    size_t len;
    busy(cancel ? "Keeping it on the watch..." : "Calling it back...", -1);
    snprintf(path, sizeof(path), "/api/ds/recall?s=%s&slot=%d&cancel=%d", st->session, slot, cancel);
    int r = post(path, NULL, 0, &resp, &len, NULL);
    if (r == 200 && link_parse(st, resp, LINK_LINK, NULL, msg, sizeof(msg)) == 0)
        toast(cancel ? "It stays on the watch" : "It comes to the PC at the watch's next sync", GOOD);
    else {
        describe_failure(r, resp, msg, sizeof(msg));
        toast(msg, ACCENT);
    }
    if (r > 0)
        free(resp);
    dirty = 1;
}

// ---- what's selected -------------------------------------------------------------

static const Mon *selected_mon(void)
{
    if (state != S_MAIN || !connected)
        return NULL;
    if (tab == TAB_PARTY)
        return st->party[sel_party].used ? &st->party[sel_party] : NULL;
    if (tab == TAB_BOXES)
        return st->boxes[box][sel_box].used ? &st->boxes[box][sel_box] : NULL;
    return NULL;
}

static int moving_count(void)
{
    return st->nout + st->nin;
}

static void act_on_selection(void)
{
    char title[80], body[240], arg[128];
    if (tab == TAB_PARTY || tab == TAB_BOXES) {
        const Mon *m = selected_mon();
        if (!m)
            return;
        if (m->egg) {
            info("It's an egg", "Eggs stay in the game until they hatch.");
            return;
        }
        if (!m->can_send) {
            info("It can't go to the watch", m->reason[0] ? m->reason : "The Mac says no.");
            return;
        }
        snprintf(title, sizeof(title), "Send %s to the watch?", m->nick);
        snprintf(body, sizeof(body), "It leaves this save now (a backup stays on the SD card) and goes to the "
                                     "watch at its next sync. It keeps its level, moves, nature and IVs.");
        if (tab == TAB_PARTY)
            snprintf(arg, sizeof(arg), "kind=send&where=party:%d", sel_party);
        else
            snprintf(arg, sizeof(arg), "kind=send&where=box:%d:%d", box, sel_box);
        confirm(A_SEND, title, body, "Send", arg, 0);
    } else if (tab == TAB_WATCH) {
        if (sel_watch >= st->nteam)
            return;
        const WatchMon *w = &st->team[sel_watch];
        if (w->egg) {
            info("It's an egg", "Eggs stay on the watch until they hatch.");
            return;
        }
        if (w->recalled) {
            snprintf(title, sizeof(title), "Keep %s on the watch?", w->name);
            confirm(A_UNRECALL, title, "It was going to come to the PC at the watch's next sync.", "Keep it", NULL, w->slot);
        } else {
            snprintf(title, sizeof(title), "Bring %s to the PC?", w->name);
            snprintf(body, sizeof(body), "It leaves the watch at its next sync and waits in MOVING. %s",
                     w->from_save ? "Its levels and evolutions from the watch come with it."
                                  : "It joins your save as a new Pokemon, with you as its trainer.");
            confirm(A_RECALL, title, body, "Bring it", NULL, w->slot);
        }
    } else if (tab == TAB_MOVING) {
        if (sel_moving >= moving_count())
            return;
        int out = sel_moving < st->nout;
        const Transit *t = out ? &st->outbox[sel_moving] : &st->inbox[sel_moving - st->nout];
        if (t->reserved) {
            info("Busy", "This one is being written to a save right now.");
            return;
        }
        if (out) {
            snprintf(title, sizeof(title), "Put %s back in your box?", t->name);
            snprintf(arg, sizeof(arg), "kind=cancel&id=%s", t->id);
            confirm(A_CANCEL, title, "It hasn't reached the watch yet, so it goes back into this save.", "Put back", arg, 0);
        } else {
            snprintf(title, sizeof(title), "Put %s in a box?", t->name);
            snprintf(body, sizeof(body), "It goes in the first free slot, starting with %s. %s",
                     st->box_names[box][0] ? st->box_names[box] : "this box",
                     t->from_save ? "It comes home with what it gained on the watch."
                                  : "It becomes a Pokemon of yours, met in a link trade.");
            snprintf(arg, sizeof(arg), "kind=deposit&id=%s&box=%d", t->id, box);
            confirm(A_DEPOSIT, title, body, "Put in box", arg, 0);
        }
    }
}

static void deposit_all(void)
{
    if (!st->nin)
        return;
    char title[80], arg[128];
    snprintf(title, sizeof(title), "Put all %d in your boxes?", st->nin);
    snprintf(arg, sizeof(arg), "kind=deposit&all=1&box=%d", box);
    confirm(A_DEPOSIT_ALL, title, "They go in the first free slots, starting with the box you last looked at.",
            "Put all", arg, 0);
}

static void open_menu(void)
{
    memset(&modal, 0, sizeof(modal));
    modal.kind = M_MENU;
    modal.action = A_MENU;
    snprintf(modal.title, sizeof(modal.title), "TamaPoke Link");
    modal.opts[0] = "Refresh";
    modal.opts[1] = "Choose another save";
    modal.opts[2] = "Mac address";
    modal.opts[3] = "Exit";
    modal.opts[4] = "Back";
    modal.nopt = 5;
    dirty = 1;
}

static void enter_addr(void)
{
    snprintf(addr_buf, sizeof(addr_buf), "%s", cfg.host);
    addr_sel = 0;
    state = S_ADDR;
    dirty = 1;
}

static void enter_pick(void)
{
    nsaves = saves_scan(saves, MAX_SAVES);
    pick_sel = 0;
    for (int i = 0; i < nsaves; i++)
        if (strcmp(saves[i].path, cfg.save) == 0)
            pick_sel = i;
    pick_top = pick_sel >= PICK_ROWS ? pick_sel - PICK_ROWS + 1 : 0;
    connected = 0;
    state = S_PICK;
    dirty = 1;
}

static void choose_save(int i)
{
    snprintf(save_path, sizeof(save_path), "%s", saves[i].path);
    snprintf(save_name, sizeof(save_name), "%s", saves[i].name);
    state = S_WIFI;
    plat_wifi_retry();
    dirty = 1;
}

static void modal_choose(int opt)
{
    Modal m = modal;
    modal.kind = M_NONE;
    dirty = 1;
    if (m.kind == M_MENU) {
        if (opt == 0)
            refresh_link(0);
        else if (opt == 1)
            enter_pick();
        else if (opt == 2)
            enter_addr();
        else if (opt == 3)
            quit = 1;
        return;
    }
    if (m.kind != M_CONFIRM || opt != 0)
        return;
    switch (m.action) {
    case A_SEND: do_change(m.arg, "On its way to the watch"); break;
    case A_CANCEL: do_change(m.arg, "Back in your box"); break;
    case A_DEPOSIT: do_change(m.arg, "Put in your box"); break;
    case A_DEPOSIT_ALL: do_change(m.arg, "All put away"); break;
    case A_RECALL: do_recall(m.iarg, 0); break;
    case A_UNRECALL: do_recall(m.iarg, 1); break;
    }
}

// A game's icon, as the DSi menu shows it, `scale` times its 32 px; a cartridge
// drawn by hand when the save's ROM wasn't found beside it.
static void game_icon(Screen *s, int x, int y, const SaveFile *f, int scale)
{
    if (f->has_icon) {
        blit(s, x, y, f->icon, 32, 32, scale);
        return;
    }
    int u = scale;   // a DS card: grey, the top corner cut, a label and contacts
    panel(s, x + 4 * u, y + 2 * u, 24 * u, 28 * u, 2, RGB(0x9C, 0xA4, 0xB0), RIM);
    for (int k = 0; k < 5 * u; k++) {   // the cut corner, in the tile's colour, edged
        fill(s, x + 4 * u, y + 2 * u + k, 5 * u - k, 1, SLATE2);
        fill(s, x + 4 * u + 5 * u - k, y + 2 * u + k, 1, 1, RIM);
    }
    fill(s, x + 8 * u, y + 8 * u, 16 * u, 14 * u, WHITE);
    fill(s, x + 10 * u, y + 11 * u, 12 * u, 2 * u, CYAN_D);
    fill(s, x + 10 * u, y + 15 * u, 8 * u, 2 * u, MUTED);
    for (int k = 0; k < 5; k++)
        fill(s, x + (8 + k * 3) * u, y + 25 * u, 2 * u, 3 * u, GOLD);
}

// What to call a save: its file name without ".sav" (a ROM hack's banner keeps
// the original game's title, so the name says more).
static void save_label(const SaveFile *f, char *out, size_t n)
{
    snprintf(out, n, "%s", f->name);
    size_t l = strlen(out);
    if (l > 4 && strcasecmp(out + l - 4, ".sav") == 0)
        out[l - 4] = '\0';
}

// ---- drawing: top screen -------------------------------------------------------------

// The title bar: the app's name and, on the right, who's playing.
static void header(Screen *s, const char *right)
{
    band(s, 0, 0, SW, 16, "TamaPoke", CURSOR, right);
    text_sh(s, 12 + text_w("TamaPoke", 1) + 4, 4, "Link", CURSOR, CHALK_SH, 1);
}

static void label_value(Screen *s, int x, int y, const char *label, const char *value, int vw)
{
    text(s, x, y, label, MUTED, 1);
    ink_fit(s, x + 44, y, value[0] ? value : "-", 1, vw - 44);
}

// The games' type colours and short names, by the ROM's type number.
static const struct {
    const char *name;
    px c;
} TYPES[] = {
    { "NORMAL", RGB(168, 168, 120) }, { "FIGHT", RGB(192, 48, 40) },   { "FLYING", RGB(168, 144, 240) },
    { "POISON", RGB(160, 64, 160) },  { "GROUND", RGB(224, 192, 104) }, { "ROCK", RGB(184, 160, 56) },
    { "BUG", RGB(168, 184, 32) },     { "GHOST", RGB(112, 88, 152) },   { "STEEL", RGB(184, 184, 208) },
    { "FIRE", RGB(240, 128, 48) },    { "WATER", RGB(104, 144, 240) },  { "GRASS", RGB(120, 200, 80) },
    { "ELECTR", RGB(248, 208, 48) },  { "PSYCHC", RGB(248, 88, 136) },  { "ICE", RGB(152, 216, 216) },
    { "DRAGON", RGB(112, 56, 248) },  { "DARK", RGB(112, 88, 72) },     { "FAIRY", RGB(238, 153, 172) },
};
#define NTYPES ((int)(sizeof(TYPES) / sizeof(TYPES[0])))

// Text with a 1 px shadow, centred on cx, for light text on colour.
static void text_shadow(Screen *s, int cx, int y, const char *str, px c, px shadow)
{
    int x = cx - text_w(str, 1) / 2;
    text(s, x + 1, y + 1, str, shadow, 1);
    text(s, x, y, str, c, 1);
}

// Body text in a light window (the games' text box) -> the y under it.
static int message(Screen *s, int x, int y, int w, const char *body)
{
    int h = text_wrap_h(w - 18, body, 11) + 12;
    win(s, x, y, w, h, LIGHT, 0);
    text_wrap_sh(s, x + 9, y + 7, w - 18, body, INK, INK_SH, 11);
    return y + h;
}

// A key hint along the bottom of the top screen.
static void hint(Screen *s, const char *str)
{
    text_sh(s, 8, SH - 12, str, FAINT, CHALK_SH, 1);
}

// The 80x80 portrait in a dark rim.
static void portrait_frame(Screen *s, int x, int y, int species, int shiny, const char *name, int egg)
{
    panel(s, x - 1, y - 1, 84, 84, 3, RIM, RIM);
    panel(s, x, y, 82, 82, 2, SLATE2, CYAN);
    if (egg)
        draw_egg(s, x + 1, y + 1, 80);
    else
        draw_big(s, x + 1, y + 1, 2, species, shiny, name);
}

// The name in big letters on a dark plate, with its gender and a star if shiny.
static void name_plate(Screen *s, int x, int y, int w, const char *name, char gender, int shiny)
{
    win(s, x, y, w, 23, DARKW, 0);
    int nx = chalk_fit(s, x + 7, y + 4, name, 2, w - 30);
    if (gender == 'M' || gender == 'F')
        nx = text_sh(s, nx + 3, y + 8, gender_glyph(gender), gender == 'F' ? PINK : BLUE, CHALK_SH, 1);
    if (shiny)
        text_sh(s, nx + 4, y + 8, "\x0f", GOLD, CHALK_SH, 1);
}

// One move, like the games' move buttons: name, then the type badge and PP.
static void move_card(Screen *s, int x, int y, const Mon *m, int i)
{
    const int w = 120, h = 20;
    if (i >= m->nmoves) {
        chevron(s, x, y, w, h, 5, SLATE2, NIGHT, RIM);
        text_center(s, x + w / 2, y + 6, "-", FAINT, 1);
        return;
    }
    int t = m->move_type[i];
    px tc = t >= 0 && t < NTYPES ? TYPES[t].c : RGB(150, 150, 150);
    chevron(s, x, y, w, h, 5, SLATE, SLATE2, tc);
    char name[24];
    snprintf(name, sizeof(name), "%s", m->moves[i]);
    if (text_w(name, 1) > w - 18)   // too long: let text_fit shorten it
        chalk_fit(s, x + 9, y + 2, name, 1, w - 18);
    else
        chalk(s, x + (w - text_w(name, 1)) / 2, y + 2, name, 1);
    // the type badge
    int bx = x + 10, by = y + 10;
    fill(s, bx, by, 40, 9, mix(tc, BLACK, 6, 16));
    fill(s, bx + 1, by + 1, 38, 7, tc);
    text_shadow(s, bx + 20, by + 1, t >= 0 && t < NTYPES ? TYPES[t].name : "?", WHITE, mix(tc, BLACK, 10, 16));
    // PP, coloured as it runs low
    int pp = m->move_pp[i], max = m->move_max[i];
    px pc = CHALK;
    if (max) {
        if (pp == 0)
            pc = RGB(240, 88, 72);
        else if (pp * 4 <= max)
            pc = RGB(248, 152, 56);
        else if (pp * 2 <= max)
            pc = RGB(248, 216, 80);
    }
    char v[16];
    text(s, bx + 46, by + 1, "PP", GOLD, 1);
    if (max)
        snprintf(v, sizeof(v), "%d/%d", pp, max);
    else
        snprintf(v, sizeof(v), "-");
    text_sh(s, x + w - 10 - text_w(v, 1), by + 1, v, pc, CHALK_SH, 1);
}

static void top_mon(Screen *s, const Mon *m)
{
    portrait_frame(s, 6, 18, m->species, m->shiny, m->nick, m->egg);
    const int x = 92, w = SW - 6 - x;
    name_plate(s, x, 18, w, m->egg ? "Egg" : m->nick, m->egg ? '-' : m->gender, m->shiny);
    if (m->egg) {
        message(s, x, 44, w, "It hatches in the game.");
        return;
    }
    win(s, x, 43, w, 57, LIGHT, 0);
    char line[96];
    int lx = tag(s, x + 6, 47, "Lv", GOLD);
    snprintf(line, sizeof(line), "%d", m->level);
    lx = ink(s, lx + 3, 48, line, 1);
    if (strcmp(m->nick, m->species_name) != 0)
        snprintf(line, sizeof(line), "%s  #%03d", m->species_name, m->species);
    else
        snprintf(line, sizeof(line), "#%03d", m->species);
    text_fit(s, lx + 8, 48, line, MUTED, 1, x + w - lx - 14);
    char nat[48];
    if (m->nat_up >= 0 && m->nat_down >= 0)
        snprintf(nat, sizeof(nat), "%s (+%s -%s)", m->nature, STAT_NAMES[m->nat_up], STAT_NAMES[m->nat_down]);
    else
        snprintf(nat, sizeof(nat), "%s", m->nature);
    label_value(s, x + 6, 59, "Nature", nat, w - 12);
    label_value(s, x + 6, 68, "Ability", m->ability, w - 12);
    label_value(s, x + 6, 77, "Item", m->item, w - 12);
    label_value(s, x + 6, 86, "Trainer", m->ot, w - 12);

    // moves, two by two
    for (int i = 0; i < 4; i++)
        move_card(s, 6 + (i % 2) * 124, 102 + (i / 2) * 21, m, i);

    // stats: a column per stat, rows Base / IV / EV / Stat
    static const char *ROWS[4] = { "Base", "IV", "EV", "Stat" };
    const int px0 = 4, py = 144, lx0 = 10, cx0 = 40, cw = 35;
    win(s, px0, py, SW - 8, SH - py, LIGHT, 0);
    for (int i = 0; i < 6; i++) {
        px c = i == m->nat_up ? UPC : i == m->nat_down ? DOWNC : INK;
        char v[16];
        snprintf(v, sizeof(v), "%s%s", STAT_NAMES[i], i == m->nat_up ? "\x1e" : i == m->nat_down ? "\x1f" : "");
        text_sh(s, cx0 + (i + 1) * cw - 4 - text_w(v, 1), py + 3, v, c, INK_SH, 1);
    }
    fill(s, lx0, py + 11, SW - 20, 1, LINE);
    for (int r = 0; r < 4; r++) {
        int y = py + 13 + r * 8;
        if (r == 3)
            fill(s, lx0 - 2, y - 1, SW - 16, 9, mix(PAPER2, CYAN, 4, 16));
        text(s, lx0, y, ROWS[r], MUTED, 1);
        for (int i = 0; i < 6; i++) {
            int val = r == 0 ? m->base[i] : r == 1 ? m->ivs[i] : r == 2 ? m->evs[i] : m->stats[i];
            char v[16];
            snprintf(v, sizeof(v), "%d", val);
            int vx = cx0 + (i + 1) * cw - 4 - text_w(v, 1);
            if (r == 0)
                text(s, vx, y, v, MUTED, 1);
            else
                text_sh(s, vx, y, v, (r == 1 && val == 31) ? GOOD : INK, INK_SH, 1);
        }
    }
}

// A title in a band, then what it's about in a text box.
static int top_note(Screen *s, int y, const char *title, const char *body)
{
    band(s, 6, y, SW - 12, 18, title, CURSOR, NULL);
    return message(s, 6, y + 22, SW - 12, body);
}

static void top_watch(Screen *s, const WatchMon *w)
{
    portrait_frame(s, 6, 18, w->species, w->shiny, w->name, w->egg);
    const int x = 92, ww = SW - 6 - x;
    name_plate(s, x, 18, ww, w->egg ? "Egg" : w->name, '-', w->shiny);
    win(s, x, 43, ww, 46, LIGHT, 0);
    char line[96];
    int lx = x + 6;
    if (!w->egg) {
        lx = tag(s, lx, 47, "Lv", GOLD);
        snprintf(line, sizeof(line), "%d", w->level);
        lx = ink(s, lx + 3, 48, line, 1) + 8;
    }
    text_fit(s, lx, 48, w->species_name, MUTED, 1, x + ww - lx - 6);
    ink(s, x + 6, 61, w->from_save ? "From your save" : "Raised on the watch", 1);
    if (w->recalled)
        tag(s, x + 6, 74, "Coming to the PC at next sync", CURSOR);
    const char *how = w->egg ? "Eggs stay on the watch until they hatch."
                      : w->recalled ? "A: keep it on the watch instead."
                      : w->from_save ? "A: bring it to the PC. Its levels and evolutions from the watch come with it."
                                     : "A: bring it to the PC. It joins your save as a new Pokemon, with you as its trainer.";
    message(s, 6, 96, SW - 12, how);
    char a[32], when[64];
    ago(a, sizeof(a), st->watch_ago);
    snprintf(when, sizeof(when), "The watch last synced %s.", a);
    hint(s, when);
}

static void top_transit(Screen *s, const Transit *t, int out)
{
    portrait_frame(s, 6, 18, t->species, t->shiny, t->name, 0);
    const int x = 92, w = SW - 6 - x;
    name_plate(s, x, 18, w, t->name, '-', t->shiny);
    win(s, x, 43, w, 46, LIGHT, 0);
    char line[16];
    int lx = tag(s, x + 6, 47, "Lv", GOLD);
    snprintf(line, sizeof(line), "%d", t->level);
    lx = ink(s, lx + 3, 48, line, 1) + 8;
    text_fit(s, lx, 48, t->species_name, MUTED, 1, x + w - lx - 6);
    ink(s, x + 6, 61, out ? "On its way to the watch" : "Back from the watch", 1);
    tag(s, x + 6, 74, out ? "TO THE WATCH" : "TO A BOX", out ? BLUE : GOOD);
    const char *how = t->reserved ? "Being written to a save right now."
                      : out ? "It joins the watch's team at the next sync, if there's room (6 at most). "
                              "A: put it back in your box instead."
                      : t->from_save ? "It came from this save and goes home with what it gained on the watch. "
                                       "A: put it in a box. X: put them all away."
                                     : "Raised on the watch: it becomes a Pokemon of yours, met in a link trade. "
                                       "A: put it in a box. X: put them all away.";
    message(s, 6, 96, SW - 12, how);
}

static int blink(void);
static void card(Screen *s, int x, int y, int w, int h, int selected);

// ---- the Pokédex (DEX tab) -----------------------------------------------------------
// The list of every entry; A opens one: where to find it (on a map of the region) and
// how it evolves. From the hack's docs, through the Mac (link/dex.py).

enum { DV_LIST, DV_WHERE, DV_EVO };
#define DEX_ROW 15
#define DEX_ROWS ((SH - TAB_H - 2) / DEX_ROW)
#define SPOT_ROW 26
#define SPOT_ROWS ((SH - TAB_H - 16) / SPOT_ROW)
#define EVO_ROW 36
#define EVO_ROWS ((SH - TAB_H - 16) / EVO_ROW)
#define MAP_W 256
#define MAP_H 136
#define MAP_NAME_U "U1"   // dexmap.VERSION on the Mac: a new version is a new file
#define MAP_NAME_J "J1"

static DexMon *dexl;
static int ndex, dex_sel, dex_top, dex_failed;
static DexEntry *dent;
static uint16_t *dex_map(char region, int fetch);
static int dex_view = DV_LIST, spot_sel, spot_top, evo_sel, evo_top;
static uint16_t *dex_maps[2];

static void owned(int dex, int *in_save, int *on_watch)
{
    *in_save = *on_watch = 0;
    for (int i = 0; i < 6; i++)
        *in_save += st->party[i].used && !st->party[i].egg && st->party[i].species == dex;
    for (int b = 0; b < BOXES; b++)
        for (int i = 0; i < BOX_SLOTS; i++)
            *in_save += st->boxes[b][i].used && !st->boxes[b][i].egg && st->boxes[b][i].species == dex;
    for (int i = 0; i < st->nteam; i++)
        *on_watch += !st->team[i].egg && st->team[i].species == dex;
}

static int dex_load_list(void)
{
    if (dexl)
        return 0;
    if (!connected)
        return -1;
    char *resp = NULL, err[160];
    size_t len;
    busy("Opening the Pokedex...", -1);
    int r = post("/api/ds/dex", NULL, 0, &resp, &len, NULL);
    if (r > 0 && dex_parse_list(resp, &dexl, &ndex, err, sizeof(err)) == 0 && ndex) {
        free(resp);
        return 0;
    }
    if (r <= 0)
        describe_failure(r, resp, err, sizeof(err));
    if (r > 0)
        free(resp);
    dex_failed = 1;
    info("Can't open the Pokedex", err);
    return -1;
}

static int dex_index(const char *k)
{
    for (int i = 0; i < ndex; i++)
        if (strcmp(dexl[i].k, k) == 0)
            return i;
    return -1;
}

// Open entry k (from the list, an evolution, or Y on a Pokémon).
static int dex_open(const char *k)
{
    if (!dent && !(dent = malloc(sizeof(*dent))))
        return -1;
    char path[64], *resp = NULL, err[160];
    size_t len;
    snprintf(path, sizeof(path), "/api/ds/dex?k=%s", k);
    busy("Looking it up...", -1);
    int r = post(path, NULL, 0, &resp, &len, NULL);
    if (r > 0 && dex_parse_entry(resp, dent, err, sizeof(err)) == 0) {
        free(resp);
        int i = dex_index(k);
        if (i >= 0)
            dex_sel = i;
        dex_view = DV_WHERE;
        spot_sel = spot_top = evo_sel = evo_top = 0;
        for (int e = 0; e < dent->nevo; e++)   // start on the step that leads to it
            if (strcmp(dent->evo[e].bk, k) == 0) {
                evo_sel = e;
                break;
            }
        for (int w = 0; w < dent->nspot; w++)   // its maps, before they're drawn
            if (dent->spot[w].region == 'U' || dent->spot[w].region == 'J')
                dex_map(dent->spot[w].region, 1);
        tab = TAB_DEX;
        dirty = 1;
        return 0;
    }
    if (r <= 0)
        describe_failure(r, resp, err, sizeof(err));
    if (r > 0)
        free(resp);
    info("Can't open that entry", err);
    return -1;
}

// Y on a Pokémon in the party, a box or the watch: its entry.
static void dex_open_species(int species)
{
    if (dex_load_list() != 0)
        return;
    char k[16];
    snprintf(k, sizeof(k), "%d-0", species);
    int i = dex_index(k);
    for (int j = 0; i < 0 && j < ndex; j++)   // keyed differently in the docs: by number
        if (dexl[j].dex == species)
            i = j;
    if (i < 0) {
        info("Not in the Pokedex", "The docs don't have this Pokemon.");
        return;
    }
    dex_open(dexl[i].k);
}

// The region's map: from memory, the SD card, or (with fetch, never while drawing) the Mac.
static uint16_t *dex_map(char region, int fetch)
{
    int ri = region == 'J';
    if (dex_maps[ri])
        return dex_maps[ri];
    const size_t bytes = MAP_W * MAP_H * 2;
    uint16_t *m = malloc(bytes);
    if (!m)
        return NULL;
    const char *name = ri ? MAP_NAME_J : MAP_NAME_U;
    if (map_load(name, m, bytes) != (long)bytes) {
        if (!fetch) {
            free(m);
            return NULL;
        }
        char path[32], *resp = NULL;
        size_t len;
        snprintf(path, sizeof(path), "/api/ds/map?r=%c", ri ? 'J' : 'U');
        busy("Getting the map...", -1);
        int r = connected ? post(path, NULL, 0, &resp, &len, NULL) : -1;
        if (r != 200 || len != bytes) {
            if (r > 0)
                free(resp);
            free(m);
            return NULL;
        }
        memcpy(m, resp, bytes);
        free(resp);
        map_store(name, m, bytes);
    }
    dex_maps[ri] = m;
    return m;
}

static void type_badge(Screen *s, int x, int y, int t)
{
    if (t < 0 || t >= NTYPES)
        return;
    px tc = TYPES[t].c;
    fill(s, x, y, 40, 9, mix(tc, BLACK, 6, 16));
    fill(s, x + 1, y + 1, 38, 7, tc);
    text_shadow(s, x + 20, y + 1, TYPES[t].name, WHITE, mix(tc, BLACK, 10, 16));
}

static void ball_icon(Screen *s, int x, int y)
{
    static const char *B[7] = { "  ###  ", " #RRR# ", "#RRRRR#", "##WOW##", "#WWWWW#", " #WWW# ", "  ###  " };
    for (int j = 0; j < 7; j++)
        for (int i = 0; i < 7; i++) {
            char c = B[j][i];
            if (c != ' ')
                fill(s, x + i, y + j, 1, 1, c == '#' ? RIM : c == 'R' ? ACCENT : WHITE);
        }
}

static px phase_col(const char *phase)
{
    return strcmp(phase, "Story") == 0 ? GOOD : strcmp(phase, "Post-game") == 0 ? RGB(128, 88, 200)
         : strcmp(phase, "Johto") == 0 ? GOLD : MUTED;
}

// ---- bottom screen

static void dex_list(Screen *s)
{
    room(s, TAB_H, SH - TAB_H);
    if (!dexl) {
        message(s, 12, 36, SW - 24, dex_failed ? "The Pokedex didn't open. Press A to try again."
                                              : "Opening the Pokedex...");
        return;
    }
    if (dex_sel < dex_top)
        dex_top = dex_sel;
    if (dex_sel >= dex_top + DEX_ROWS)
        dex_top = dex_sel - DEX_ROWS + 1;
    for (int r = 0; r < DEX_ROWS && dex_top + r < ndex; r++) {
        int i = dex_top + r, y = TAB_H + 2 + r * DEX_ROW;
        const DexMon *m = &dexl[i];
        int sel = i == dex_sel;
        if (sel) {
            vgrad(s, 0, y, SW - 5, DEX_ROW, SKY, SKY2);
            fill(s, 0, y, SW - 5, 1, WHITE);
            fill(s, 0, y + DEX_ROW - 1, SW - 5, 1, RIM);
        } else {
            fill(s, 0, y, SW - 5, DEX_ROW, r % 2 ? SLATE2 : SLATE);
            fill(s, 0, y + DEX_ROW - 1, SW - 5, 1, RIM);
        }
        char no[16];
        snprintf(no, sizeof(no), "%04d", m->dex);
        text(s, 6, y + 4, no, sel ? CHALK : MUTED, 1);
        int a, b;
        owned(m->dex, &a, &b);
        if (a || b)
            ball_icon(s, 33, y + 4);
        if (sel)
            chalk_fit(s, 44, y + 4, m->name, 1, 120);
        else if (m->found)
            ink_fit(s, 44, y + 4, m->name, 1, 120);
        else
            text_fit(s, 44, y + 4, m->name, MUTED, 1, 120);
        type_badge(s, 166, y + 3, m->t1);
        type_badge(s, 208, y + 3, m->t2);
    }
    // where we are in the list
    int bar = (SH - TAB_H - 4) * DEX_ROWS / (ndex > DEX_ROWS ? ndex : DEX_ROWS);
    int by = TAB_H + 2 + (SH - TAB_H - 4 - bar) * dex_top / (ndex > DEX_ROWS ? ndex - DEX_ROWS : 1);
    panel(s, SW - 4, by, 3, bar < 6 ? 6 : bar, 1, CURSOR, CURSOR);
}

// A row of choices like the menu bar: the one you're on in a light window with
// the orange-red rim, the others in white letters on the dark bar.
static void menu_strip(Screen *s, int y, int n, const int *xs, const char *const *labels, int on)
{
    vgrad(s, 0, y, SW, TAB_H, SLATE, NIGHT2);
    fill(s, 0, y + TAB_H - 2, SW, 1, CYAN_D);
    fill(s, 0, y + TAB_H - 1, SW, 1, RIM);
    for (int i = 0; i < n; i++) {
        int cx = (xs[i] + xs[i + 1]) / 2;
        if (i == on) {
            win(s, xs[i] + 1, y, xs[i + 1] - xs[i] - 2, TAB_H, LIGHT, 1);
            ink(s, cx - text_w(labels[i], 1) / 2, y + 3, labels[i], 1);
        } else {
            text_sh(s, cx - text_w(labels[i], 1) / 2, y + 3, labels[i], DIM_CHALK, CHALK_SH, 1);
        }
    }
}

static void dex_subtabs(Screen *s)
{
    static const char *const names[2] = { "\x11 WHERE", "EVOLUTION" };
    const int xs[3] = { 0, SW / 2, SW };
    menu_strip(s, TAB_H, 2, xs, names, dex_view == DV_WHERE ? 0 : 1);
}

static void dex_where(Screen *s)
{
    room(s, TAB_H, SH - TAB_H);
    dex_subtabs(s);
    if (!dent->nspot) {
        char msg[200];
        const char *from = NULL;
        for (int e = 0; e < dent->nevo; e++)
            if (strcmp(dent->evo[e].bk, dent->m.k) == 0)
                from = dent->evo[e].aname;
        if (from)
            snprintf(msg, sizeof(msg), "The docs don't list a place to catch %s. Evolve it from %s (see EVOLUTION).",
                     dent->m.name, from);
        else
            snprintf(msg, sizeof(msg), "The docs don't list a place to catch %s.", dent->m.name);
        message(s, 12, TAB_H + 26, SW - 24, msg);
        return;
    }
    if (spot_sel < spot_top)
        spot_top = spot_sel;
    if (spot_sel >= spot_top + SPOT_ROWS)
        spot_top = spot_sel - SPOT_ROWS + 1;
    for (int r = 0; r < SPOT_ROWS && spot_top + r < dent->nspot; r++) {
        int i = spot_top + r, y = TAB_H + 16 + r * SPOT_ROW;
        const DexSpot *w = &dent->spot[i];
        card(s, 6, y, SW - 12, SPOT_ROW - 3, i == spot_sel);
        int pw = 0;
        if (w->phase[0]) {
            pw = text_w(w->phase, 1) + 6;
            tag(s, SW - 12 - pw, y + 3, w->phase, phase_col(w->phase));
        }
        ink_fit(s, 12, y + 3, w->place, 1, SW - 30 - pw);
        text_fit_sh(s, 12, y + 13, w->detail, i == spot_sel ? INK : MUTED, CHALK_SH, 1, SW - 30);
    }
    if (dent->nspot > SPOT_ROWS) {
        char more[24];
        snprintf(more, sizeof(more), "%d/%d", spot_sel + 1, dent->nspot);
        tag(s, SW - 6 - text_w(more, 1) - 6, SH - 12, more, GOLD);
    }
}

static void dex_evolution(Screen *s)
{
    room(s, TAB_H, SH - TAB_H);
    dex_subtabs(s);
    if (!dent->nevo) {
        char msg[96];
        snprintf(msg, sizeof(msg), "%s does not evolve.", dent->m.name);
        message(s, 12, TAB_H + 26, SW - 24, msg);
        return;
    }
    if (evo_sel < evo_top)
        evo_top = evo_sel;
    if (evo_sel >= evo_top + EVO_ROWS)
        evo_top = evo_sel - EVO_ROWS + 1;
    for (int r = 0; r < EVO_ROWS && evo_top + r < dent->nevo; r++) {
        int i = evo_top + r, y = TAB_H + 16 + r * EVO_ROW;
        const DexEvo *v = &dent->evo[i];
        card(s, 6, y, SW - 12, EVO_ROW - 3, i == evo_sel);
        draw_mon(s, 26, y + 31, v->adex, 0, v->aname);
        text(s, 45, y + 13, "\x10", strcmp(v->bk, dent->m.k) == 0 ? CURSOR : MUTED, 1);
        draw_mon(s, 66, y + 31, v->bdex, 0, v->bname);
        char line[80];
        snprintf(line, sizeof(line), "%s > %s", v->aname, v->bname);
        ink_fit(s, 90, y + 4, line, 1, SW - 102);
        text_wrap_sh(s, 90, y + 15, SW - 102, v->how, i == evo_sel ? INK : MUTED, CHALK_SH, 9);
    }
}

// ---- top screen

static void stat_bars(Screen *s, int x, int y, const short *v)
{
    int total = 0;
    for (int i = 0; i < 6; i++) {
        char n[8];
        total += v[i];
        text(s, x, y + i * 9, STAT_NAMES[i], MUTED, 1);
        snprintf(n, sizeof(n), "%d", v[i]);
        text_sh(s, x + 46 - text_w(n, 1), y + i * 9, n, INK, INK_SH, 1);
        px c = v[i] >= 100 ? RGB(0x40, 0xC0, 0x58) : v[i] >= 60 ? RGB(0xE8, 0xB0, 0x20) : RGB(0xE0, 0x48, 0x30);
        hp_bar(s, x + 52, y + i * 9, 112, 7, v[i] > 200 ? 200 : v[i], 200, c);
    }
    char t[24];
    snprintf(t, sizeof(t), "%d", total);
    int tx = tag(s, x + 172, y + 5 * 9 - 1, "Total", GOLD);
    ink(s, tx + 4, y + 5 * 9, t, 1);
}

static void dex_top_list(Screen *s)
{
    if (!dexl || dex_sel >= ndex) {
        top_note(s, 24, "Pokedex", "Every Pokemon in Boundless Black 2, where to find it and how it evolves, "
                                   "from the hack's official docs.");
        return;
    }
    const DexMon *m = &dexl[dex_sel];
    portrait_frame(s, 6, 18, m->dex, 0, m->name, 0);
    const int x = 92, w = SW - 6 - x;
    name_plate(s, x, 18, w, m->name, '-', 0);
    win(s, x, 43, w, 50, LIGHT, 0);
    char no[16];
    snprintf(no, sizeof(no), "#%04d", m->dex);
    ink(s, x + 6, 48, no, 1);
    type_badge(s, x + 40, 47, m->t1);
    type_badge(s, x + 84, 47, m->t2);
    int a, b;
    owned(m->dex, &a, &b);
    char line[96];
    if (a || b) {
        ball_icon(s, x + 6, 60);
        if (a && b)
            snprintf(line, sizeof(line), "%d in your save, %d on the watch", a, b);
        else if (a)
            snprintf(line, sizeof(line), "%d in your save", a);
        else
            snprintf(line, sizeof(line), "%d on the watch", b);
        ink_fit(s, x + 16, 60, line, 1, w - 22);
    } else {
        text(s, x + 6, 60, "Not in your save yet", MUTED, 1);
    }
    text_wrap(s, x + 6, 72, w - 12, m->found ? "The docs say where to find it."
                                             : "Not in the wild: it evolves, or comes another way.", MUTED, 9);
    band(s, 6, 96, SW - 12, 14, "Base stats", BLUE, NULL);
    win(s, 6, 112, SW - 12, 63, LIGHT, 0);
    stat_bars(s, 16, 117, m->stats);
    hint(s, "A: where to find it, how it evolves");
}

static void dex_top_where(Screen *s)
{
    char right[64];
    snprintf(right, sizeof(right), "#%04d %s", dent->m.dex, dent->m.name);
    header(s, right);
    const DexSpot *cur = dent->nspot ? &dent->spot[spot_sel] : NULL;
    char region = cur && cur->region != '-' ? cur->region : 'U';
    if (!cur)
        for (int i = 0; i < dent->nspot && region == 'U'; i++)
            if (dent->spot[i].region == 'J')
                region = 'J';
    uint16_t *map = dex_map(region, 0);
    if (map)
        memcpy(&s->p[16 * SW], map, MAP_W * MAP_H * 2);
    else
        fill(s, 0, 16, SW, MAP_H, RGB(58, 116, 168));
    // the region's name
    const char *rname = region == 'J' ? "JOHTO" : "UNOVA";
    win(s, 4, 19, text_w(rname, 1) + 14, 14, DARKW, 0);
    chalk(s, 11, 22, rname, 1);
    if (cur && cur->region == '-')
        blend_fill(s, 0, 16, SW, MAP_H, NIGHT, 9);
    // every place it's found in this region, then the chosen one on top
    for (int i = 0; i < dent->nspot; i++) {
        const DexSpot *w = &dent->spot[i];
        if (w->region != region || w->x < 0)
            continue;
        fill(s, w->x - 2, 16 + w->y - 2, 5, 5, WHITE);
        fill(s, w->x - 1, 16 + w->y - 1, 3, 3, CURSOR);
    }
    if (cur && cur->region == region && cur->x >= 0) {
        int x = cur->x, y = 16 + cur->y, r = blink() ? 5 : 4;
        frame(s, x - r, y - r, 2 * r + 1, 2 * r + 1, WHITE);
        frame(s, x - r - 1, y - r - 1, 2 * r + 3, 2 * r + 3, CURSOR);
        fill(s, x - 2, y - 2, 5, 5, CURSOR);
        // its name, beside the mark and inside the map
        char base[56];
        snprintf(base, sizeof(base), "%s", cur->place);
        char *cut = strpbrk(base, ":,");
        if (cut)
            *cut = '\0';
        int w = text_w(base, 1) + 10, lx = x - w / 2, ly = y + 9;
        if (lx < 2)
            lx = 2;
        if (lx + w > SW - 2)
            lx = SW - 2 - w;
        if (ly + 13 > 16 + MAP_H)
            ly = y - 22;
        win(s, lx, ly, w, 13, DARKW, 0);
        chalk(s, lx + 5, ly + 3, base, 1);
    }
    // the chosen place, under the map
    room(s, 16 + MAP_H, SH - 16 - MAP_H);
    fill(s, 0, 16 + MAP_H, SW, 1, RIM);
    win(s, 3, 16 + MAP_H + 2, SW - 6, SH - 16 - MAP_H - 3, LIGHT, 0);
    const int ty = 16 + MAP_H + 6;
    if (!cur) {
        ink(s, 10, ty, "Not found in the wild.", 1);
        return;
    }
    ink_fit(s, 10, ty, cur->place, 1, SW - 20);
    char line[96];
    snprintf(line, sizeof(line), "%s%s%s", cur->detail, cur->phase[0] ? " - " : "", cur->phase);
    text_fit(s, 10, ty + 10, line, MUTED, 1, SW - 20);
    if (cur->note[0])
        text_wrap_sh(s, 10, ty + 20, SW - 20, cur->note, INK, INK_SH, 9);
    else if (cur->region == '-')
        text(s, 10, ty + 20, "Not on the map.", MUTED, 1);
}

static void dex_top_evo(Screen *s)
{
    char right[64];
    snprintf(right, sizeof(right), "#%04d %s", dent->m.dex, dent->m.name);
    header(s, right);
    if (!dent->nevo) {
        portrait_frame(s, 87, 30, dent->m.dex, 0, dent->m.name, 0);
        message(s, 40, 120, SW - 80, "It does not evolve.");
        return;
    }
    const DexEvo *v = &dent->evo[evo_sel];
    for (int side = 0; side < 2; side++) {
        int x = side ? 168 : 6, dexn = side ? v->bdex : v->adex;
        const char *name = side ? v->bname : v->aname;
        const char *k = side ? v->bk : v->ak;
        if (strcmp(k, dent->m.k) == 0)
            panel(s, x - 2, 20, 86, 86, 3, CURSOR, CURSOR);
        portrait_frame(s, x, 22, dexn, 0, name, 0);
        chalk_fit(s, x + 41 - text_w(name, 1) / 2, 108, name, 1, 90);
    }
    text_sh(s, SW / 2 - text_w("\x10", 2) / 2, 52, "\x10", CURSOR, CHALK_SH, 2);
    win(s, 6, 122, SW - 12, 50, LIGHT, 0);
    text_wrap_sh(s, 15, 129, SW - 30, v->how, INK, INK_SH, 11);
    char h[80];
    const char *other = strcmp(v->bk, dent->m.k) == 0 ? v->aname : v->bname;
    snprintf(h, sizeof(h), "A: open %s   B: back to the list", other);
    hint(s, h);
}

static void render_top(void)
{
    Screen *s = &scr_top;
    room(s, 0, SH);
    char right[64] = "";
    if (state == S_MAIN && connected)
        snprintf(right, sizeof(right), "%s  ID %s", st->trainer, st->tid);
    header(s, right);

    if (state == S_PICK && nsaves && pick_sel < nsaves) {
        const SaveFile *f = &saves[pick_sel];
        panel(s, 5, 17, 84, 84, 3, RIM, RIM);   // the icon, twice its size, on a dark tile
        panel(s, 6, 18, 82, 82, 2, SLATE2, CYAN);
        game_icon(s, 15, 27, f, 2);
        const int x = 92, w = SW - 6 - x;
        char title[96];
        save_label(f, title, sizeof(title));
        win(s, x, 18, w, 23, DARKW, 0);
        if (text_w(title, 2) <= w - 14)
            chalk(s, x + 7, 22, title, 2);
        else
            chalk_fit(s, x + 7, 26, title, 1, w - 14);
        win(s, x, 43, w, 57, LIGHT, 0);
        label_value(s, x + 8, 49, "Game", f->title[0] ? f->title : "No game file found", w - 14);
        label_value(s, x + 8, 61, "Maker", f->maker[0] ? f->maker : "-", w - 14);
        char kb[32];
        snprintf(kb, sizeof(kb), "%ld KB", f->size / 1024);
        label_value(s, x + 8, 73, "Size", kb, w - 14);
        if (strcmp(f->path, cfg.save) == 0)
            tag(s, x + 8, 85, "LAST USED", GOLD);
        if (!cfg.token[0]) {
            band(s, 6, 106, SW - 12, 16, "Not set up yet", ACCENT, NULL);
            message(s, 6, 124, SW - 12, "Put this SD card in your Mac and run python3 link/server.py --ds-setup");
        } else {
            message(s, 6, 106, SW - 12, "The DSi joins your Wi-Fi and works with TamaPoke Link on your Mac, "
                                        "which also trades with the Apple Watch. Boundless Black 2 saves work.");
        }
        hint(s, "A choose   START exit");
        return;
    }
    if (state == S_PICK) {   // no saves
        int y = top_note(s, 24, "Pick a save",
                         "Choose the game whose Pokemon you want to manage. The DSi joins your Wi-Fi and works with "
                         "TamaPoke Link on your Mac, which also trades with the Apple Watch.\n"
                         "Pokemon Boundless Black 2 saves work.");
        if (!cfg.token[0]) {
            band(s, 6, y + 6, SW - 12, 16, "Not set up yet", ACCENT, NULL);
            message(s, 6, y + 24, SW - 12, "Put this SD card in your Mac and run python3 link/server.py --ds-setup");
        }
        hint(s, "START exit");
        return;
    }
    if (state == S_WIFI) {
        const char *detail = "";
        plat_wifi(&detail);
        int y = top_note(s, 24, "Joining Wi-Fi", detail[0] ? detail : "...");
        message(s, 6, y + 6, SW - 12,
                "The DSi uses its own Internet settings (System Settings > Internet). WPA2 networks go in "
                "Advanced Setup, connections 4 to 6. The Mac must be on the same network.");
        hint(s, "B back");
        return;
    }
    if (state == S_ERROR) {
        top_note(s, 24, err_title, err_text);
        return;
    }
    if (state == S_ADDR) {
        top_note(s, 24, "Mac address",
                 "Type the address TamaPoke Link shows on the Mac (its terminal prints it when it starts), "
                 "or tap Find to look for it on the Wi-Fi.");
        return;
    }

    // main screens
    if (tab == TAB_PARTY || tab == TAB_BOXES) {
        const Mon *m = selected_mon();
        if (m) {
            top_mon(s, m);
            return;
        }
        if (tab == TAB_BOXES) {
            char t[64];
            snprintf(t, sizeof(t), "%s", st->box_names[box]);
            char b[200];
            snprintf(b, sizeof(b), "%d of 30 slots used.\n\nLeft and right at the edges change box. "
                                   "A on a Pokemon sends it to the watch.", box_count(st, box));
            top_note(s, 24, t, b);
        } else {
            top_note(s, 24, "Your party", "A on a Pokemon sends it to the watch. The party keeps at least one.");
        }
        return;
    }
    if (tab == TAB_WATCH) {
        if (sel_watch < st->nteam) {
            top_watch(s, &st->team[sel_watch]);
            return;
        }
        top_note(s, 24, "On the watch",
                 "Open TamaPoke on the watch, swipe past your last Pokemon and tap Sync with PC. Its team shows up here.");
        return;
    }
    if (tab == TAB_MOVING) {
        if (sel_moving < moving_count()) {
            int out = sel_moving < st->nout;
            top_transit(s, out ? &st->outbox[sel_moving] : &st->inbox[sel_moving - st->nout], out);
            return;
        }
        top_note(s, 24, "Nothing moving",
                 "Pokemon you send wait here until the watch syncs. Ones the watch sends back (Status > Send to PC) "
                 "wait here until you put them in a box.");
        return;
    }
    if (tab == TAB_DEX) {
        if (dex_view == DV_LIST || !dent)
            dex_top_list(s);
        else if (dex_view == DV_WHERE)
            dex_top_where(s);
        else
            dex_top_evo(s);
        return;
    }
    // log: an overview
    band(s, 6, 24, SW - 12, 18, "Connected", GOOD, NULL);
    win(s, 6, 46, SW - 12, 52, LIGHT, 0);
    char line[200], a[32];
    snprintf(line, sizeof(line), "%s:%d", cfg.host, cfg.port);
    label_value(s, 14, 52, "Mac", line, SW - 28);
    label_value(s, 14, 62, "Save", save_name, SW - 28);
    int total = 0;
    for (int b = 0; b < BOXES; b++)
        total += box_count(st, b);
    int party = 0;
    for (int i = 0; i < 6; i++)
        party += st->party[i].used;
    snprintf(line, sizeof(line), "%d in the party, %d in the boxes", party, total);
    label_value(s, 14, 72, "Game", line, SW - 28);
    ago(a, sizeof(a), st->watch_ago);
    snprintf(line, sizeof(line), "%d on its team, synced %s", st->nteam, a);
    label_value(s, 14, 82, "Watch", line, SW - 28);
    message(s, 6, 104, SW - 12,
            "Every change backs the save up first (tamapoke/backups on the SD card, the last 10) and reads it "
            "back after writing. SELECT refreshes, START opens the menu.");
}

// ---- drawing: bottom screen ----------------------------------------------------------

static void tab_label(int i, char *out, size_t n)
{
    int k = i == TAB_MOVING ? moving_count() : 0;
    if (k)
        snprintf(out, n, "%s %d", TAB_NAMES[i], k);
    else
        snprintf(out, n, "%s", TAB_NAMES[i]);
}

// Where each tab starts (xs[NTABS] = SW): as wide as its label, the rest shared out.
static void tab_spans(int *xs)
{
    int w[NTABS], total = 0;
    char label[24];
    for (int i = 0; i < NTABS; i++) {
        tab_label(i, label, sizeof(label));
        w[i] = text_w(label, 1);
        total += w[i];
    }
    int extra = (SW - total) / NTABS, x = 0;
    for (int i = 0; i < NTABS; i++) {
        xs[i] = x;
        x += w[i] + extra;
    }
    xs[NTABS] = SW;
}

// The menu bar, like the iPhone's.
static void tabs(Screen *s)
{
    int xs[NTABS + 1];
    tab_spans(xs);
    char labels[NTABS][24];
    const char *ls[NTABS];
    for (int i = 0; i < NTABS; i++) {
        tab_label(i, labels[i], sizeof(labels[i]));
        ls[i] = labels[i];
    }
    menu_strip(s, 0, NTABS, xs, ls, tab);
}

static int blink(void)
{
    return (frame_no / 20) % 2;
}

static void card(Screen *s, int x, int y, int w, int h, int selected)
{
    win(s, x, y, w, h, LIGHT, selected);
}

// A party (or watch team) slot, like the games' party screen: the Pokémon on the
// left with its level under it, its name and gender, then an HP bar (full: the save
// keeps a party's HP only while it's out) with its HP. hp < 0: no bar.
static void team_card(Screen *s, int x, int y, int selected, int species, int shiny, int egg, const char *name,
                      int level, char gender, int hp, const char *note, px note_c)
{
    card(s, x, y, 116, 52, selected);
    if (egg)
        draw_egg(s, x + 7, y + 5, 30);
    else
        draw_mon(s, x + 22, y + 37, species, shiny, name);
    int nx = ink_fit(s, x + 42, y + 7, egg ? "Egg" : name, 1, 56);
    if (shiny)
        text_sh(s, nx + 2, y + 7, "\x0f", GOLD, CHALK_SH, 1);
    if (gender == 'M' || gender == 'F')
        text_sh(s, x + 104, y + 7, gender_glyph(gender), gender == 'F' ? PINK : BLUE, CHALK_SH, 1);
    if (!egg) {
        char v[16];
        if (hp >= 0) {
            int bx = hp_label(s, x + 42, y + 19);
            hp_bar(s, bx + 1, y + 19, x + 108 - bx - 1, 7, hp, hp, 0);
            snprintf(v, sizeof(v), "%d/%d", hp, hp);
            text_sh(s, x + 108 - text_w(v, 1), y + 29, v, INK, INK_SH, 1);
        }
        snprintf(v, sizeof(v), "Lv.%d", level);
        ink(s, x + 8, y + 40, v, 1);
    }
    if (note)
        text_sh(s, x + 108 - text_w(note, 1), y + 40, note, note_c, CHALK_SH, 1);
}

// The thin lines joining the party's slots, as in the games.
static void party_links(Screen *s, int n)
{
    for (int i = 0; i + 1 < n; i++) {
        int y = TAB_H + 8 + (i / 2) * 58 + 26;
        if (i % 2 == 0)   // across, left to right
            fill(s, 124, y, 8, 2, CYAN_D);
        else              // down, from the right column to the next left one
            fill(s, 128, y, 2, 58, CYAN_D);
    }
}

static void party_cards(Screen *s)
{
    room(s, TAB_H, SH - TAB_H);
    int n = 0;
    for (int i = 0; i < 6; i++)
        if (st->party[i].used)
            n = i + 1;
    party_links(s, n);
    for (int i = 0; i < 6; i++) {
        int x = 8 + (i % 2) * 124, y = TAB_H + 8 + (i / 2) * 58;
        const Mon *m = &st->party[i];
        if (!m->used) {
            hollow(s, x, y, 116, 52);
            continue;
        }
        team_card(s, x, y, i == sel_party, m->species, m->shiny, m->egg, m->nick, m->level, m->gender,
                  m->stats[0] > 0 ? m->stats[0] : -1, m->egg || m->can_send ? NULL : "stays", MUTED);
    }
}

static void box_grid(Screen *s)
{
    room(s, TAB_H, SH - TAB_H);
    // the box name on a dark band, with arrows
    vgrad(s, 0, TAB_H, SW, 16, SLATE, SLATE2);
    fill(s, 0, TAB_H + 14, SW, 1, CYAN);
    fill(s, 0, TAB_H + 15, SW, 1, RIM);
    text_sh(s, 8, TAB_H + 4, "\x11", CURSOR, CHALK_SH, 1);
    text_sh(s, SW - 8 - text_w("\x10", 1), TAB_H + 4, "\x10", CURSOR, CHALK_SH, 1);
    const char *name = st->box_names[box][0] ? st->box_names[box] : "BOX";
    char n[16];
    snprintf(n, sizeof(n), "%d/30", box_count(st, box));
    int w = text_w(name, 1) + 6 + text_w(n, 1) + 6;
    int x0 = SW / 2 - w / 2;
    x0 = chalk(s, x0, TAB_H + 4, name, 1);
    tag(s, x0 + 6, TAB_H + 3, n, box_count(st, box) >= 30 ? ACCENT : GOLD);

    for (int i = 0; i < BOX_SLOTS; i++) {
        int c = i % 6, r = i / 6;
        int x = 8 + c * 40, y = TAB_H + 17 + r * 32;
        const Mon *m = &st->boxes[box][i];
        if (i == sel_box)   // the slot you're on lights up
            plate(s, x + 1, y, 38, 31, SKY, SKY2, RIM, WHITE, RGB(0x98, 0xE0, 0xFF));
        else if (m->used)
            plate(s, x + 1, y, 38, 31, PAPER, PAPER2, RIM, CYAN_D, SLATE_LINE);
        else
            hollow(s, x + 1, y, 38, 31);
        if (m->used) {
            if (m->egg)
                draw_egg(s, x + 6, y + 2, SMALL);
            else
                draw_mon(s, x + 20, y + 30, m->species, m->shiny, m->nick);
            if (m->shiny)
                text_sh(s, x + 30, y + 2, "\x0f", GOLD, CHALK_SH, 1);
        }
    }
}

static void watch_cards(Screen *s)
{
    room(s, TAB_H, SH - TAB_H);
    party_links(s, st->nteam);
    if (!st->nteam) {
        message(s, 12, TAB_H + 22, SW - 24, "Nothing from the watch yet. On the watch: swipe past your last "
                                           "Pokemon and tap Sync with PC.");
        return;
    }
    for (int i = 0; i < 6; i++) {
        int x = 8 + (i % 2) * 124, y = TAB_H + 8 + (i / 2) * 58;
        if (i >= st->nteam) {
            hollow(s, x, y, 116, 52);
            continue;
        }
        const WatchMon *w = &st->team[i];
        team_card(s, x, y, i == sel_watch, w->species, w->shiny, w->egg, w->name, w->level, '-', -1,
                  w->recalled ? "to the PC" : w->from_save ? "from save" : NULL, w->recalled ? CURSOR : MUTED);
    }
}

// A small heading on the dark room: an orange tick and white letters.
static void heading(Screen *s, int x, int y, const char *str)
{
    fill(s, x, y, 3, 8, CURSOR);
    chalk(s, x + 6, y, str, 1);
}

static void moving_list(Screen *s)
{
    room(s, TAB_H, SH - TAB_H);
    int n = moving_count();
    if (!n) {
        message(s, 12, TAB_H + 22, SW - 24, "Nothing on the way. Send a Pokemon from PARTY or BOXES, or from "
                                           "the watch (Status > Send to PC).");
        return;
    }
    // rows of 34 px under two section labels; scroll to keep the selection visible
    int rows_visible = 4, top = sel_moving >= rows_visible ? sel_moving - rows_visible + 1 : 0;
    int y = TAB_H + 4;
    int shown_out_label = 0, shown_in_label = 0;
    for (int i = top; i < n && y < SH - 20; i++) {
        int out = i < st->nout;
        if (out && !shown_out_label) {
            heading(s, 8, y, "TO THE WATCH");
            y += 11;
            shown_out_label = 1;
        }
        if (!out && !shown_in_label) {
            heading(s, 8, y, "BACK FROM THE WATCH");
            y += 11;
            shown_in_label = 1;
        }
        const Transit *t = out ? &st->outbox[i] : &st->inbox[i - st->nout];
        card(s, 8, y, SW - 16, 32, i == sel_moving);
        draw_mon(s, 26, y + 31, t->species, t->shiny, t->name);
        int nx = ink_fit(s, 44, y + 6, t->name, 1, 120);
        if (t->shiny)
            text(s, nx + 3, y + 6, "\x0f", GOLD, 1);
        char lv[16];
        snprintf(lv, sizeof(lv), "%d", t->level);
        int lx = tag(s, 44, y + 17, "Lv", GOLD);
        lx = ink(s, lx + 3, y + 18, lv, 1);
        text_fit_sh(s, lx + 8, y + 18, t->species_name, i == sel_moving ? INK : MUTED, CHALK_SH, 1, 150 - lx);
        const char *act = t->reserved ? "busy" : out ? "Put back" : "Put in box";
        px ac = t->reserved ? MUTED : out ? BLUE : GOOD;
        int bw = text_w(act, 1) + 12;
        int bx = SW - 16 - bw, by = y + 9;
        panel(s, bx, by, bw, 14, 3, RIM, RIM);
        panel(s, bx + 1, by + 1, bw - 2, 12, 2, ac, ac);
        fill(s, bx + 3, by + 2, bw - 6, 1, mix(ac, WHITE, 7, 16));
        text(s, bx + 6, by + 4, act, RIM, 1);
        y += 36;
    }
    if (st->nin > 1) {
        int w = text_w("put all in boxes", 1);
        int x = tag(s, SW - 10 - w - 16, SH - 13, "X", GOLD);
        text_sh(s, x + 4, SH - 12, "put all in boxes", CHALK, CHALK_SH, 1);
    }
}

static void log_list(Screen *s)
{
    room(s, TAB_H, SH - TAB_H);
    if (!st->nlog) {
        message(s, 12, TAB_H + 22, SW - 24, "Nothing yet.");
        return;
    }
    win(s, 4, TAB_H + 4, SW - 8, SH - TAB_H - 8, LIGHT, 0);
    int y = TAB_H + 9;
    for (int i = log_top; i < st->nlog && y < SH - 18; i++) {
        char a[32];
        ago(a, sizeof(a), st->log[i].ago);
        if (i > log_top)
            fill(s, 10, y - 3, SW - 20, 1, LINE);
        if (y + text_wrap_h(SW - 80, st->log[i].text, 10) > SH - 10)
            break;
        text(s, 10, y, a, MUTED, 1);
        y = text_wrap_sh(s, 70, y, SW - 80, st->log[i].text, INK, INK_SH, 10) + 5;
    }
}

static void pick_list(Screen *s)
{
    room(s, 0, SH);
    static const char *const label[1] = { "SAVES ON THE SD CARD" };
    vgrad(s, 0, 0, SW, TAB_H, SLATE, NIGHT2);
    fill(s, 0, TAB_H - 2, SW, 1, CYAN_D);
    fill(s, 0, TAB_H - 1, SW, 1, RIM);
    fill(s, 4, 3, 3, 8, CURSOR);
    chalk(s, 11, 3, label[0], 1);
    if (!nsaves) {
        message(s, 12, TAB_H + 22, SW - 24, "No saves found. Games keep them as .sav files (TWiLight Menu++: "
                                           "roms/nds/saves).");
        return;
    }
    for (int i = pick_top, row = 0; i < nsaves && row < PICK_ROWS; i++, row++) {
        int y = TAB_H + 4 + row * PICK_ROW, sel = i == pick_sel;
        const SaveFile *f = &saves[i];
        card(s, 6, y, SW - 12, PICK_ROW - 4, sel);
        // the icon on a little dark tile, as on the DSi menu
        panel(s, 13, y + 3, 34, 34, 2, SLATE2, sel ? WHITE : CYAN_D);
        game_icon(s, 14, y + 4, f, 1);
        char title[96];
        save_label(f, title, sizeof(title));
        ink_fit(s, 54, y + 6, title, 1, SW - 70);
        px sub = sel ? INK : MUTED;
        text_fit_sh(s, 54, y + 17, f->title[0] ? f->title : "Game file not found", sub, CHALK_SH, 1, SW - 70);
        char where[256];
        snprintf(where, sizeof(where), "%s", f->path);
        char *slash = strrchr(where, '/');
        if (slash)
            *slash = '\0';
        if (strcmp(f->path, cfg.save) == 0)
            strncat(where, "  (last used)", sizeof(where) - strlen(where) - 1);
        text_fit_sh(s, 54, y + 27, where, sel ? DIM_CHALK : FAINT, CHALK_SH, 1, SW - 70);
    }
    if (pick_top > 0)
        text_right(s, SW - 4, 3, "\x1e", CHALK, 1);
    if (pick_top + PICK_ROWS < nsaves)
        text_right(s, SW - 14, 3, "\x1f", CHALK, 1);
}

static void wifi_screen(Screen *s)
{
    room(s, 0, SH);
    const char *detail = "";
    int w = plat_wifi(&detail);
    int k = (int)(frame_no / 8 % 4);
    for (int i = 0; i < 3; i++) {   // a Wi-Fi fan, lighting up in turn
        px c = (w == WIFI_JOINING && i < k) ? CURSOR : SLATE;
        panel(s, 128 - 12 - i * 12, 70 - i * 10, 24 + i * 24, 6, 2, c, RIM);
    }
    const char *msg = w == WIFI_FAILED ? "Couldn't join the Wi-Fi" : "Joining the Wi-Fi...";
    chalk(s, 128 - text_w(msg, 1) / 2, 96, msg, 1);
    if (w == WIFI_FAILED)
        text_center(s, 128, 120, "A try again   B back", FAINT, 1);
}

static const char *ERR_LABELS[] = { "Try again", "Change the Mac address", "Choose another save", "Exit" };

static void error_screen(Screen *s)
{
    room(s, 0, SH);
    for (int i = 0; i < nerr_opts; i++) {
        int y = 30 + i * 30;
        command(s, 28, y, 200, 24, ERR_LABELS[err_opts[i]], err_opts[i] == E_EXIT ? ACCENT : BLUE, i == err_sel);
    }
}

static const char *ADDR_KEYS[] = { "1", "2", "3", "4", "5", "6", "7", "8", "9", ".", "0", "\x11", "Find", "OK", "Cancel" };

static void addr_screen(Screen *s)
{
    room(s, 0, SH);
    win(s, 16, 6, SW - 32, 26, LIGHT, 0);
    char shown[80];
    snprintf(shown, sizeof(shown), "%s%s", addr_buf, blink() ? "_" : "");
    ink(s, 25, 15, shown, 1);
    for (int i = 0; i < 15; i++) {
        int c = i % 3, r = i / 3;
        int x = 40 + c * 60, y = 38 + r * 30;
        int action = i >= 12;
        win(s, x, y, 54, 26, action ? DARKW : LIGHT, i == addr_sel);
        int tx = x + 27 - text_w(ADDR_KEYS[i], 1) / 2;
        if (action)
            chalk(s, tx, y + 9, ADDR_KEYS[i], 1);
        else
            ink(s, tx, y + 9, ADDR_KEYS[i], 1);
    }
}

static void modal_draw(Screen *s)
{
    if (modal.kind == M_NONE)
        return;
    blend_fill(s, 0, 0, SW, SH, NIGHT, 10);
    if (modal.kind == M_MENU) {
        int h = 24 + modal.nopt * 24;   // input_modal's hit areas use the same
        int y0 = (SH - h) / 2;
        win(s, 40, y0, 176, h, DARKW, 0);
        chalk(s, 128 - text_w(modal.title, 1) / 2, y0 + 7, modal.title, 1);
        for (int i = 0; i < modal.nopt; i++) {
            int y = y0 + 22 + i * 24;
            px tint = i == 3 ? ACCENT : i == modal.nopt - 1 ? MUTED : BLUE;
            command(s, 52, y, 152, 20, modal.opts[i], tint, i == modal.sel);
        }
        return;
    }
    band(s, 12, 28, SW - 24, 18, modal.title, CURSOR, NULL);
    win(s, 12, 48, SW - 24, 114, LIGHT, 0);
    text_wrap_sh(s, 22, 56, SW - 44, modal.body, INK, INK_SH, 11);
    for (int i = 0; i < modal.nopt; i++) {
        int w = modal.nopt == 1 ? 96 : 104;
        int x = modal.nopt == 1 ? 80 : 20 + i * 112;
        int y = 134;
        int primary = i == 0 && modal.kind == M_CONFIRM;
        char label[48];
        snprintf(label, sizeof(label), "%s %s", i == 0 ? "A" : "B", modal.opts[i]);
        command(s, x, y, w, 20, label, primary ? GOOD : MUTED, i == modal.sel);
    }
}

static void render_bottom(void)
{
    Screen *s = &scr_bot;
    switch (state) {
    case S_PICK: pick_list(s); break;
    case S_WIFI: wifi_screen(s); break;
    case S_ERROR: error_screen(s); break;
    case S_ADDR: addr_screen(s); break;
    default:
        if (tab == TAB_PARTY)
            party_cards(s);
        else if (tab == TAB_BOXES)
            box_grid(s);
        else if (tab == TAB_WATCH)
            watch_cards(s);
        else if (tab == TAB_MOVING)
            moving_list(s);
        else if (tab == TAB_DEX)
            dex_view == DV_LIST || !dent ? dex_list(s) : dex_view == DV_WHERE ? dex_where(s) : dex_evolution(s);
        else
            log_list(s);
        tabs(s);
        break;
    }
    if (toast_msg[0] && plat_ms() < toast_until) {
        int w = text_w(toast_msg, 1) + 24;
        if (w > SW - 8)
            w = SW - 8;
        int x = (SW - w) / 2;
        win(s, x, SH - 24, w, 20, DARKW, 0);
        fill(s, x + 5, SH - 20, 3, 12, toast_col);
        chalk_fit(s, x + 13, SH - 18, toast_msg, 1, w - 20);
    }
    modal_draw(s);
}

static void clamp_selection(void)
{
    int n = moving_count();
    if (sel_moving >= n)
        sel_moving = n ? n - 1 : 0;
    if (sel_watch >= st->nteam)
        sel_watch = st->nteam ? st->nteam - 1 : 0;
    if (log_top >= st->nlog)
        log_top = st->nlog ? st->nlog - 1 : 0;
}

static void render(void)
{
    clamp_selection();
    render_top();
    render_bottom();
}

// ---- input ---------------------------------------------------------------------------

static int hit(const Input *in, int x, int y, int w, int h)
{
    return in->touch && in->tx >= x && in->tx < x + w && in->ty >= y && in->ty < y + h;
}

static void grid_move(int *sel, int cols, int count, uint32_t k)
{
    int s = *sel;
    if (k & K_LEFT && s % cols > 0)
        s--;
    if (k & K_RIGHT && s % cols < cols - 1 && s + 1 < count)
        s++;
    if (k & K_UP && s - cols >= 0)
        s -= cols;
    if (k & K_DOWN && s + cols < count)
        s += cols;
    *sel = s;
}

static void input_modal(const Input *in)
{
    uint32_t k = in->repeat;
    if (modal.kind == M_MENU) {
        if (k & K_UP && modal.sel > 0)
            modal.sel--;
        if (k & K_DOWN && modal.sel < modal.nopt - 1)
            modal.sel++;
        int h = 24 + modal.nopt * 24, y0 = (SH - h) / 2;
        for (int i = 0; i < modal.nopt; i++)
            if (hit(in, 52, y0 + 22 + i * 24, 152, 20))
                modal_choose(i);
        if (in->down & K_A)
            modal_choose(modal.sel);
        else if (in->down & (K_B | K_START))
            modal.kind = M_NONE;
        dirty = 1;
        return;
    }
    if (k & K_LEFT && modal.sel > 0)
        modal.sel--;
    if (k & K_RIGHT && modal.sel < modal.nopt - 1)
        modal.sel++;
    for (int i = 0; i < modal.nopt; i++) {
        int w = modal.nopt == 1 ? 96 : 104, x = modal.nopt == 1 ? 80 : 20 + i * 112;   // as modal_draw
        if (hit(in, x, 134, w, 20)) {
            modal_choose(i);
            return;
        }
    }
    if (in->down & K_A)
        modal_choose(modal.sel);
    else if (in->down & K_B)
        modal.kind = M_NONE;
    dirty = 1;
}

static void input_dex(const Input *in, uint32_t k)
{
    if (!dexl) {
        if (in->down & K_A) {
            dex_failed = 0;
            dex_load_list();
        }
        return;
    }
    if (dex_view == DV_LIST || !dent) {
        if (k & K_UP && dex_sel > 0)
            dex_sel--;
        if (k & K_DOWN && dex_sel < ndex - 1)
            dex_sel++;
        if (k & K_LEFT)
            dex_sel = dex_sel > DEX_ROWS ? dex_sel - DEX_ROWS : 0;
        if (k & K_RIGHT)
            dex_sel = dex_sel + DEX_ROWS < ndex ? dex_sel + DEX_ROWS : ndex - 1;
        int open = (in->down & K_A) != 0;
        if (in->touch && in->ty >= TAB_H + 2) {
            int i = dex_top + (in->ty - TAB_H - 2) / DEX_ROW;
            if (i < ndex) {
                open = i == dex_sel;
                dex_sel = i;
            }
        }
        if (open)
            dex_open(dexl[dex_sel].k);
        return;
    }
    // an entry
    if (in->down & K_B) {
        dex_view = DV_LIST;
        return;
    }
    if (in->down & K_X)
        dex_view = dex_view == DV_WHERE ? DV_EVO : DV_WHERE;
    if (in->touch && in->ty >= TAB_H && in->ty < TAB_H + 14) {
        dex_view = in->tx < SW / 2 ? DV_WHERE : DV_EVO;
        return;
    }
    if (dex_view == DV_WHERE) {
        if (k & K_UP && spot_sel > 0)
            spot_sel--;
        if (k & K_DOWN && spot_sel < dent->nspot - 1)
            spot_sel++;
        if (in->touch && in->ty >= TAB_H + 16) {
            int i = spot_top + (in->ty - TAB_H - 16) / SPOT_ROW;
            if (i < dent->nspot)
                spot_sel = i;
        }
        return;
    }
    if (k & K_UP && evo_sel > 0)
        evo_sel--;
    if (k & K_DOWN && evo_sel < dent->nevo - 1)
        evo_sel++;
    int open = (in->down & K_A) != 0;
    if (in->touch && in->ty >= TAB_H + 16) {
        int i = evo_top + (in->ty - TAB_H - 16) / EVO_ROW;
        if (i < dent->nevo) {
            open = i == evo_sel;
            evo_sel = i;
        }
    }
    if (open && dent->nevo) {
        const DexEvo *v = &dent->evo[evo_sel];
        char k2[8];
        snprintf(k2, sizeof(k2), "%s", strcmp(v->bk, dent->m.k) == 0 ? v->ak : v->bk);
        if (dex_open(k2) == 0)
            dex_view = DV_EVO;
    }
}

static void input_main(const Input *in)
{
    uint32_t k = in->repeat;
    if (in->down & K_L)
        tab = (tab + NTABS - 1) % NTABS;
    if (in->down & K_R)
        tab = (tab + 1) % NTABS;
    if (in->touch && in->ty < TAB_H) {
        int xs[NTABS + 1];
        tab_spans(xs);
        for (int i = 0; i < NTABS; i++)
            if (in->tx >= xs[i] && in->tx < xs[i + 1])
                tab = i;
        dirty = 1;
        return;
    }
    if (in->down & K_START) {
        open_menu();
        return;
    }
    if (in->down & K_SELECT) {
        refresh_link(0);
        return;
    }
    int act = (in->down & K_A) != 0;
    if (tab == TAB_PARTY) {
        grid_move(&sel_party, 2, 6, k);
        for (int i = 0; i < 6; i++)
            if (hit(in, 8 + (i % 2) * 124, TAB_H + 8 + (i / 2) * 58, 116, 52)) {
                act = sel_party == i;
                sel_party = i;
            }
    } else if (tab == TAB_BOXES) {
        int c = sel_box % 6;
        if (k & K_LEFT && c == 0) {
            box = (box + BOXES - 1) % BOXES;
            sel_box += 5;
        } else if (k & K_RIGHT && c == 5) {
            box = (box + 1) % BOXES;
            sel_box -= 5;
        } else {
            grid_move(&sel_box, 6, BOX_SLOTS, k);
        }
        if (hit(in, 0, TAB_H, 40, 16))
            box = (box + BOXES - 1) % BOXES;
        else if (hit(in, SW - 40, TAB_H, 40, 16))
            box = (box + 1) % BOXES;
        for (int i = 0; i < BOX_SLOTS; i++)
            if (hit(in, 8 + (i % 6) * 40, TAB_H + 17 + (i / 6) * 32, 40, 32)) {
                act = sel_box == i;
                sel_box = i;
            }
    } else if (tab == TAB_WATCH) {
        grid_move(&sel_watch, 2, st->nteam ? st->nteam : 1, k);
        for (int i = 0; i < st->nteam; i++)
            if (hit(in, 8 + (i % 2) * 124, TAB_H + 8 + (i / 2) * 58, 116, 52)) {
                act = sel_watch == i;
                sel_watch = i;
            }
    } else if (tab == TAB_MOVING) {
        int n = moving_count();
        if (k & K_UP && sel_moving > 0)
            sel_moving--;
        if (k & K_DOWN && sel_moving < n - 1)
            sel_moving++;
        if (in->down & K_X)
            deposit_all();
        if (in->touch && in->ty > TAB_H && n) {
            // rows are 36 px apart under their labels: find the row under the pen
            int rows_visible = 4, top = sel_moving >= rows_visible ? sel_moving - rows_visible + 1 : 0;
            int y = TAB_H + 4, lo = 0, li = 0;
            for (int i = top; i < n && y < SH - 20; i++) {
                int out = i < st->nout;
                if (out && !lo) { y += 11; lo = 1; }
                if (!out && !li) { y += 11; li = 1; }
                if (hit(in, 8, y, SW - 16, 32)) {
                    act = sel_moving == i;
                    sel_moving = i;
                }
                y += 36;
            }
        }
    } else if (tab == TAB_LOG) {
        if (k & K_UP && log_top > 0)
            log_top--;
        if (k & K_DOWN && log_top < st->nlog - 1)
            log_top++;
    } else if (tab == TAB_DEX) {
        input_dex(in, k);
        dirty = 1;
        return;
    }
    if (in->down & K_Y) {   // its Pokédex entry
        const Mon *m = selected_mon();
        int species = m && !m->egg ? m->species : 0;
        if (tab == TAB_WATCH && sel_watch < st->nteam && !st->team[sel_watch].egg)
            species = st->team[sel_watch].species;
        if (species > 0) {
            dex_open_species(species);
            dirty = 1;
            return;
        }
    }
    if (act)
        act_on_selection();
    dirty = 1;
}

static void input_pick(const Input *in)
{
    uint32_t k = in->repeat;
    if (k & K_UP && pick_sel > 0)
        pick_sel--;
    if (k & K_DOWN && pick_sel < nsaves - 1)
        pick_sel++;
    if (pick_sel < pick_top)
        pick_top = pick_sel;
    if (pick_sel >= pick_top + PICK_ROWS)
        pick_top = pick_sel - PICK_ROWS + 1;
    int act = (in->down & K_A) != 0;
    for (int i = pick_top, row = 0; i < nsaves && row < PICK_ROWS; i++, row++)
        if (hit(in, 6, TAB_H + 4 + row * PICK_ROW, SW - 12, PICK_ROW - 4)) {
            act = pick_sel == i;
            pick_sel = i;
        }
    if (act && nsaves)
        choose_save(pick_sel);
    if (in->down & K_START)
        quit = 1;
    dirty = 1;
}

static void input_error(const Input *in)
{
    uint32_t k = in->repeat;
    if (k & K_UP && err_sel > 0)
        err_sel--;
    if (k & K_DOWN && err_sel < nerr_opts - 1)
        err_sel++;
    int choice = -1;
    for (int i = 0; i < nerr_opts; i++)
        if (hit(in, 28, 30 + i * 30, 200, 24))
            choice = i;
    if (in->down & K_A)
        choice = err_sel;
    if (in->down & K_B)
        choice = nerr_opts - 2;   // choose another save
    dirty = 1;
    if (choice < 0)
        return;
    switch (err_opts[choice]) {
    case E_RETRY:
        settings_load(&cfg);   // the card may have been set up on the Mac meanwhile
        state = S_WIFI;
        break;
    case E_ADDR: enter_addr(); break;
    case E_PICK: enter_pick(); break;
    case E_EXIT: quit = 1; break;
    }
}

static void input_addr(const Input *in)
{
    uint32_t k = in->repeat;
    grid_move(&addr_sel, 3, 15, k);
    int key = (in->down & K_A) ? addr_sel : -1;
    for (int i = 0; i < 15; i++)
        if (hit(in, 40 + (i % 3) * 60, 38 + (i / 3) * 30, 54, 26)) {
            key = i;
            addr_sel = i;
        }
    if (in->down & K_B)
        key = 11;   // backspace
    dirty = 1;
    if (key < 0)
        return;
    size_t n = strlen(addr_buf);
    if (key <= 10 && n < 15) {
        addr_buf[n] = ADDR_KEYS[key][0];
        addr_buf[n + 1] = '\0';
    } else if (key == 11 && n) {
        addr_buf[n - 1] = '\0';
    } else if (key == 12) {
        char ip[40];
        int port = 0;
        busy("Looking for the Mac on the Wi-Fi...", -1);
        if (net_discover(cfg.port ? cfg.port : 8642, ip, sizeof(ip), &port) == 0) {
            snprintf(addr_buf, sizeof(addr_buf), "%s", ip);
            cfg.port = port;
            toast("Found it", GOOD);
        } else {
            toast("No Mac answered. Is TamaPoke Link running?", ACCENT);
        }
    } else if (key == 13) {
        snprintf(cfg.host, sizeof(cfg.host), "%s", addr_buf);
        settings_save(&cfg);
        state = S_WIFI;   // connect again with it
    } else if (key == 14) {
        state = connected ? S_MAIN : S_ERROR;
    }
}

// ---- the loop ------------------------------------------------------------------------

void app_init(const char *root)
{
    store_init(root);
    settings_load(&cfg);
    st = calloc(1, sizeof(*st));
    ports = calloc(NPORT, sizeof(*ports));
    sprs = calloc(NSPR, sizeof(*sprs));
    enter_pick();
}

int app_frame(const Input *in)
{
    frame_no++;
    if (quit)
        return -1;

    if (modal.kind != M_NONE)
        input_modal(in);
    else if (state == S_PICK)
        input_pick(in);
    else if (state == S_MAIN)
        input_main(in);
    else if (state == S_ERROR)
        input_error(in);
    else if (state == S_ADDR)
        input_addr(in);
    else if (state == S_WIFI) {
        const char *detail;
        int w = plat_wifi(&detail);
        if (in->down & K_B)
            enter_pick();
        else if (w == WIFI_READY)
            connect_flow();
        else if (w == WIFI_FAILED && in->down & K_A)
            plat_wifi_retry();
        if (frame_no % 8 == 0)
            dirty = 1;
    }
    if (quit)
        return -1;

    if (state == S_MAIN && modal.kind == M_NONE) {
        if (tab == TAB_DEX && !dexl && !dex_failed && connected)
            dex_load_list();   // the first time the tab opens
        if (pump_portraits() || pump_sprites())
            dirty = 1;
        if (plat_ms() - last_refresh > 20000)
            refresh_link(1);   // what the watch did meanwhile
    }
    if (toast_msg[0] && plat_ms() >= toast_until) {
        toast_msg[0] = '\0';
        dirty = 1;
    }
    if (frame_no % 20 == 0 && (state == S_MAIN || state == S_PICK || state == S_ADDR || state == S_ERROR))
        dirty = 1;   // the cursor's blink
    if (frame_no % 4 == 0 && state == S_MAIN && modal.kind == M_NONE && tab != TAB_LOG)
        dirty = 1;   // the sprites' idle animation, at 15 frames a second

    if (!dirty)
        return 0;
    render();
    dirty = 0;
    return 1;
}
