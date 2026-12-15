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

#include "gfx.h"
#include "link.h"
#include "net.h"
#include "plat.h"
#include "store.h"

// ---- look --------------------------------------------------------------------

#define INK RGB(36, 36, 44)
#define MUTED RGB(111, 110, 120)
#define PAPER RGB(243, 241, 236)
#define CARD RGB(255, 255, 255)
#define LINE RGB(222, 218, 208)
#define SLOT RGB(236, 233, 225)
#define ACCENT RGB(224, 87, 79)
#define ACCENT_D RGB(170, 58, 52)
#define GOOD RGB(63, 155, 90)
#define UPC RGB(212, 80, 63)
#define DOWNC RGB(63, 116, 212)
#define DARK RGB(36, 36, 44)
#define DARK2 RGB(58, 58, 70)
#define GREY RGB(160, 158, 170)
#define WHITE RGB(255, 255, 255)
#define BLACK RGB(0, 0, 0)
#define GOLD RGB(226, 170, 30)
#define TEAL_A RGB(132, 210, 196)
#define TEAL_B RGB(78, 166, 156)
#define TEAL_D RGB(38, 104, 98)
#define TEAL_L RGB(170, 228, 216)

#define TAB_H 14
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

static px gender_col(char g)
{
    return g == 'F' ? UPC : DOWNC;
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
    panel(s, x, y, size, size, 2, SLOT, LINE);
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
    panel(s, x, y, size, size, 2, SLOT, LINE);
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
    blend_fill(s, 0, 0, SW, SH, DARK, 9);
    panel(s, 24, 66, 208, 60, 3, CARD, DARK);
    text_wrap(s, 36, 76, 184, msg, INK, 10);
    if (pct >= 0) {
        panel(s, 36, 104, 184, 10, 2, SLOT, LINE);
        if (pct > 0)
            fill(s, 38, 106, 180 * (pct > 100 ? 100 : pct) / 100, 6, ACCENT);
    } else {
        // a little stepping dot, so it doesn't look stuck
        int k = (int)(plat_ms() / 200 % 6);
        for (int i = 0; i < 6; i++)
            fill(s, 108 + i * 8, 108, 4, 4, i == k ? ACCENT : LINE);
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
    pick_top = pick_sel > 5 ? pick_sel - 5 : 0;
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

// ---- drawing: top screen -------------------------------------------------------------

static void header(Screen *s, const char *right)
{
    fill(s, 0, 0, SW, 16, DARK);
    int x = text(s, 6, 4, "TamaPoke", WHITE, 1);
    text(s, x + 3, 4, "Link", ACCENT, 1);
    if (right)
        text_right(s, SW - 6, 4, right, GREY, 1);
}

static void label_value(Screen *s, int x, int y, const char *label, const char *value, int vw)
{
    text(s, x, y, label, MUTED, 1);
    text_fit(s, x + 44, y, value[0] ? value : "-", INK, 1, vw - 44);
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

// Text with a 1 px shadow, for light text on colour.
static void text_shadow(Screen *s, int cx, int y, const char *str, px c, px shadow)
{
    int x = cx - text_w(str, 1) / 2;
    text(s, x + 1, y + 1, str, shadow, 1);
    text(s, x, y, str, c, 1);
}

// One move, like the games' move buttons: name, then the type badge and PP.
static void move_card(Screen *s, int x, int y, const Mon *m, int i)
{
    const int w = 120, h = 21;
    if (i >= m->nmoves) {
        chevron(s, x, y, w, h, 5, RGB(214, 210, 200), RGB(200, 196, 186), LINE);
        text_center(s, x + w / 2, y + 7, "-", GREY, 1);
        return;
    }
    int t = m->move_type[i];
    px tc = t >= 0 && t < NTYPES ? TYPES[t].c : RGB(150, 150, 150);
    chevron(s, x, y, w, h, 5, RGB(62, 66, 62), RGB(30, 32, 30), tc);
    char name[24];
    snprintf(name, sizeof(name), "%s", m->moves[i]);
    if (text_w(name, 1) > w - 18) {   // too long: let text_fit shorten it
        int nx = x + (w - (w - 18)) / 2;
        text_fit(s, nx, y + 3, name, WHITE, 1, w - 18);
    } else {
        text_center(s, x + w / 2, y + 3, name, WHITE, 1);
    }
    // the type badge
    int bx = x + 10, by = y + 11;
    fill(s, bx, by, 40, 9, mix(tc, BLACK, 6, 16));
    fill(s, bx + 1, by + 1, 38, 7, tc);
    text_shadow(s, bx + 20, by + 1, t >= 0 && t < NTYPES ? TYPES[t].name : "?", WHITE, mix(tc, BLACK, 10, 16));
    // PP, coloured as it runs low
    int pp = m->move_pp[i], max = m->move_max[i];
    px pc = WHITE;
    if (max) {
        if (pp == 0)
            pc = RGB(240, 88, 72);
        else if (pp * 4 <= max)
            pc = RGB(248, 152, 56);
        else if (pp * 2 <= max)
            pc = RGB(248, 216, 80);
    }
    char v[16];
    text(s, bx + 46, by + 1, "PP", RGB(200, 204, 196), 1);
    if (max)
        snprintf(v, sizeof(v), "%d/%d", pp, max);
    else
        snprintf(v, sizeof(v), "-");
    text_right(s, x + w - 10, by + 1, v, pc, 1);
}

static void top_mon(Screen *s, const Mon *m)
{
    panel(s, 6, 17, 82, 82, 2, CARD, LINE);
    if (m->egg)
        draw_egg(s, 7, 18, 80);
    else
        draw_big(s, 7, 18, 2, m->species, m->shiny, m->nick);
    int x = 96;
    int nx = text_fit(s, x, 19, m->egg ? "Egg" : m->nick, INK, 2, 134);
    if (!m->egg && m->gender != '-')
        nx = text(s, nx + 3, 23, gender_glyph(m->gender), gender_col(m->gender), 1);
    if (m->shiny)
        text(s, nx + 4, 23, "\x0f", GOLD, 1);
    char line[96];
    if (m->egg) {
        text(s, x, 39, "Hatches in the game.", MUTED, 1);
        return;
    }
    if (strcmp(m->nick, m->species_name) != 0)
        snprintf(line, sizeof(line), "Lv %d  %s  #%03d", m->level, m->species_name, m->species);
    else
        snprintf(line, sizeof(line), "Lv %d  #%03d", m->level, m->species);
    text_fit(s, x, 39, line, MUTED, 1, SW - x - 6);
    char nat[48];
    if (m->nat_up >= 0 && m->nat_down >= 0)
        snprintf(nat, sizeof(nat), "%s (+%s -%s)", m->nature, STAT_NAMES[m->nat_up], STAT_NAMES[m->nat_down]);
    else
        snprintf(nat, sizeof(nat), "%s", m->nature);
    label_value(s, x, 51, "Nature", nat, SW - x - 6);
    label_value(s, x, 62, "Ability", m->ability, SW - x - 6);
    label_value(s, x, 73, "Item", m->item, SW - x - 6);
    snprintf(line, sizeof(line), "%s", m->ot);
    label_value(s, x, 84, "Trainer", line, SW - x - 6);

    // moves, two by two
    for (int i = 0; i < 4; i++)
        move_card(s, 6 + (i % 2) * 124, 100 + (i / 2) * 22, m, i);

    // stats: a column per stat, rows Base / IV / EV / Stat
    static const char *ROWS[4] = { "Base", "IV", "EV", "Stat" };
    const int lx = 6, cx0 = 40, cw = 35;
    for (int i = 0; i < 6; i++) {
        px c = i == m->nat_up ? UPC : i == m->nat_down ? DOWNC : INK;
        char v[16];
        snprintf(v, sizeof(v), "%s%s", STAT_NAMES[i], i == m->nat_up ? "\x1e" : i == m->nat_down ? "\x1f" : "");
        text_right(s, cx0 + (i + 1) * cw - 4, 145, v, c, 1);
    }
    fill(s, lx, 154, SW - 12, 1, LINE);
    for (int r = 0; r < 4; r++) {
        int y = 156 + r * 9;
        if (r == 3)
            fill(s, lx, y - 1, SW - 12, 9, RGB(232, 229, 220));
        text(s, lx, y, ROWS[r], MUTED, 1);
        for (int i = 0; i < 6; i++) {
            int val = r == 0 ? m->base[i] : r == 1 ? m->ivs[i] : r == 2 ? m->evs[i] : m->stats[i];
            px c = r == 0 ? MUTED : (r == 1 && val == 31) ? GOOD : INK;
            char v[16];
            snprintf(v, sizeof(v), "%d", val);
            text_right(s, cx0 + (i + 1) * cw - 4, y, v, c, 1);
        }
    }
}

static void top_note(Screen *s, int y, const char *title, const char *body)
{
    if (text_w(title, 2) <= SW - 20) {
        text(s, 10, y, title, INK, 2);
        y += 22;
    } else {
        y = text_wrap(s, 10, y, SW - 20, title, INK, 11) + 6;
    }
    text_wrap(s, 10, y, SW - 20, body, MUTED, 11);
}

static void top_watch(Screen *s, const WatchMon *w)
{
    panel(s, 6, 22, 84, 84, 3, CARD, LINE);
    if (w->egg)
        draw_egg(s, 8, 24, 80);
    else
        draw_big(s, 8, 24, 2, w->species, w->shiny, w->name);
    int nx = text_fit(s, 98, 24, w->egg ? "Egg" : w->name, INK, 2, 150);
    if (w->shiny)
        text(s, nx + 4, 28, "\x0f", GOLD, 1);
    char line[96];
    snprintf(line, sizeof(line), "Lv %d  %s", w->level, w->species_name);
    text_fit(s, 98, 44, line, MUTED, 1, 150);
    text(s, 98, 58, w->from_save ? "From your save" : "Raised on the watch", INK, 1);
    if (w->recalled) {
        panel(s, 98, 72, 140, 14, 3, RGB(253, 236, 234), ACCENT);
        text(s, 104, 75, "Coming to the PC at next sync", ACCENT_D, 1);
    }
    const char *how = w->egg ? "Eggs stay on the watch until they hatch."
                      : w->recalled ? "A: keep it on the watch instead."
                      : w->from_save ? "A: bring it to the PC. Its levels and evolutions from the watch come with it."
                                     : "A: bring it to the PC. It joins your save as a new Pokemon, with you as its trainer.";
    text_wrap(s, 10, 116, SW - 20, how, MUTED, 11);
    char a[32], when[64];
    ago(a, sizeof(a), st->watch_ago);
    snprintf(when, sizeof(when), "The watch last synced %s.", a);
    text(s, 10, 176, when, MUTED, 1);
}

static void top_transit(Screen *s, const Transit *t, int out)
{
    panel(s, 6, 22, 84, 84, 3, CARD, LINE);
    draw_big(s, 8, 24, 2, t->species, t->shiny, t->name);
    int nx = text_fit(s, 98, 24, t->name, INK, 2, 150);
    if (t->shiny)
        text(s, nx + 4, 28, "\x0f", GOLD, 1);
    char line[96];
    snprintf(line, sizeof(line), "Lv %d  %s", t->level, t->species_name);
    text_fit(s, 98, 44, line, MUTED, 1, 150);
    text(s, 98, 58, out ? "On its way to the watch" : "Back from the watch", INK, 1);
    const char *how = t->reserved ? "Being written to a save right now."
                      : out ? "It joins the watch's team at the next sync, if there's room (6 at most). "
                              "A: put it back in your box instead."
                      : t->from_save ? "It came from this save and goes home with what it gained on the watch. "
                                       "A: put it in a box. X: put them all away."
                                     : "Raised on the watch: it becomes a Pokemon of yours, met in a link trade. "
                                       "A: put it in a box. X: put them all away.";
    text_wrap(s, 10, 116, SW - 20, how, MUTED, 11);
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
                fill(s, x + i, y + j, 1, 1, c == '#' ? INK : c == 'R' ? ACCENT : WHITE);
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
    fill(s, 0, TAB_H, SW, SH - TAB_H, PAPER);
    if (!dexl) {
        text_wrap(s, 16, 40, SW - 32, dex_failed ? "The Pokedex didn't open. Press A to try again."
                                                 : "Opening the Pokedex...", MUTED, 11);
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
        if (sel)
            fill(s, 0, y, SW, DEX_ROW, blink() ? ACCENT : ACCENT_D);
        else if (r % 2)
            fill(s, 0, y, SW, DEX_ROW, SLOT);
        char no[16];
        snprintf(no, sizeof(no), "%04d", m->dex);
        text(s, 6, y + 4, no, sel ? WHITE : MUTED, 1);
        int a, b;
        owned(m->dex, &a, &b);
        if (a || b)
            ball_icon(s, 33, y + 4);
        text_fit(s, 44, y + 4, m->name, sel ? WHITE : m->found ? INK : MUTED, 1, 120);
        type_badge(s, 168, y + 3, m->t1);
        type_badge(s, 210, y + 3, m->t2);
    }
    // where we are in the list
    int bar = (SH - TAB_H - 4) * DEX_ROWS / (ndex > DEX_ROWS ? ndex : DEX_ROWS);
    int by = TAB_H + 2 + (SH - TAB_H - 4 - bar) * dex_top / (ndex > DEX_ROWS ? ndex - DEX_ROWS : 1);
    fill(s, SW - 3, by, 2, bar < 6 ? 6 : bar, MUTED);
}

static void dex_subtabs(Screen *s)
{
    const char *names[2] = { "WHERE", "EVOLUTION" };
    for (int i = 0; i < 2; i++) {
        int on = (i == 0) == (dex_view == DV_WHERE);
        fill(s, i * SW / 2, TAB_H, SW / 2, 14, on ? DARK2 : SLOT);
        text_center(s, i * SW / 2 + SW / 4, TAB_H + 3, names[i], on ? WHITE : MUTED, 1);
    }
    text(s, 4, TAB_H + 3, "\x11", dex_view == DV_WHERE ? GREY : MUTED, 1);
}

static void dex_where(Screen *s)
{
    fill(s, 0, TAB_H, SW, SH - TAB_H, PAPER);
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
        text_wrap(s, 16, TAB_H + 30, SW - 32, msg, MUTED, 11);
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
            pw = text_w(w->phase, 1) + 8;
            px pc = phase_col(w->phase);
            panel(s, SW - 12 - pw, y + 3, pw, 10, 3, pc, pc);
            text(s, SW - 8 - pw, y + 4, w->phase, WHITE, 1);
        }
        text_fit(s, 12, y + 3, w->place, INK, 1, SW - 30 - pw);
        text_fit(s, 12, y + 13, w->detail, MUTED, 1, SW - 30);
    }
    if (dent->nspot > SPOT_ROWS) {
        char more[24];
        snprintf(more, sizeof(more), "%d/%d", spot_sel + 1, dent->nspot);
        text_right(s, SW - 4, TAB_H + 3, more, WHITE, 1);
    }
}

static void dex_evolution(Screen *s)
{
    fill(s, 0, TAB_H, SW, SH - TAB_H, PAPER);
    dex_subtabs(s);
    if (!dent->nevo) {
        char msg[96];
        snprintf(msg, sizeof(msg), "%s does not evolve.", dent->m.name);
        text_wrap(s, 16, TAB_H + 30, SW - 32, msg, MUTED, 11);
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
        text(s, 45, y + 13, "\x10", strcmp(v->bk, dent->m.k) == 0 ? ACCENT : MUTED, 1);
        draw_mon(s, 66, y + 31, v->bdex, 0, v->bname);
        char line[80];
        snprintf(line, sizeof(line), "%s > %s", v->aname, v->bname);
        text_fit(s, 90, y + 4, line, INK, 1, SW - 102);
        text_wrap(s, 90, y + 15, SW - 102, v->how, MUTED, 9);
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
        text_right(s, x + 46, y + i * 9, n, INK, 1);
        int w = v[i] * 100 / 200;
        fill(s, x + 52, y + i * 9 + 1, 100, 5, SLOT);
        fill(s, x + 52, y + i * 9 + 1, w > 100 ? 100 : w, 5, v[i] >= 100 ? GOOD : v[i] >= 60 ? GOLD : ACCENT);
    }
    char t[24];
    snprintf(t, sizeof(t), "Total %d", total);
    text(s, x + 52 + 104, y + 5 * 9, t, MUTED, 1);
}

static void dex_top_list(Screen *s)
{
    if (!dexl || dex_sel >= ndex) {
        top_note(s, 26, "Pokedex", "Every Pokemon in Boundless Black 2, where to find it and how it evolves, "
                                   "from the hack's official docs.");
        return;
    }
    const DexMon *m = &dexl[dex_sel];
    panel(s, 6, 20, 82, 82, 2, CARD, LINE);
    draw_big(s, 7, 21, 2, m->dex, 0, m->name);
    text_fit(s, 96, 22, m->name, INK, 2, SW - 102);
    char no[16];
    snprintf(no, sizeof(no), "#%04d", m->dex);
    text(s, 96, 42, no, MUTED, 1);
    type_badge(s, 132, 41, m->t1);
    type_badge(s, 176, 41, m->t2);
    int a, b;
    owned(m->dex, &a, &b);
    char line[96];
    if (a || b) {
        ball_icon(s, 96, 56);
        if (a && b)
            snprintf(line, sizeof(line), "%d in your save, %d on the watch", a, b);
        else if (a)
            snprintf(line, sizeof(line), "%d in your save", a);
        else
            snprintf(line, sizeof(line), "%d on the watch", b);
        text_fit(s, 106, 56, line, INK, 1, SW - 112);
    } else {
        text(s, 96, 56, "Not in your save yet", MUTED, 1);
    }
    text_wrap(s, 96, 70, SW - 102, m->found ? "The docs say where to find it." : "Not found in the wild: "
              "it evolves from another, or comes another way.", MUTED, 10);
    text(s, 6, 110, "Base stats", MUTED, 1);
    stat_bars(s, 6, 122, m->stats);
    text(s, 6, 180, "A: where to find it, how it evolves", MUTED, 1);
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
    panel(s, 4, 20, text_w(rname, 1) + 10, 12, 3, DARK, DARK);
    text(s, 9, 22, rname, WHITE, 1);
    if (cur && cur->region == '-')
        blend_fill(s, 0, 16, SW, MAP_H, DARK, 9);
    // every place it's found in this region, then the chosen one on top
    for (int i = 0; i < dent->nspot; i++) {
        const DexSpot *w = &dent->spot[i];
        if (w->region != region || w->x < 0)
            continue;
        fill(s, w->x - 2, 16 + w->y - 2, 5, 5, WHITE);
        fill(s, w->x - 1, 16 + w->y - 1, 3, 3, ACCENT);
    }
    if (cur && cur->region == region && cur->x >= 0) {
        int x = cur->x, y = 16 + cur->y, r = blink() ? 5 : 4;
        frame(s, x - r, y - r, 2 * r + 1, 2 * r + 1, WHITE);
        frame(s, x - r - 1, y - r - 1, 2 * r + 3, 2 * r + 3, ACCENT);
        fill(s, x - 2, y - 2, 5, 5, ACCENT);
        // its name, beside the mark and inside the map
        char base[56];
        snprintf(base, sizeof(base), "%s", cur->place);
        char *cut = strpbrk(base, ":,");
        if (cut)
            *cut = '\0';
        int w = text_w(base, 1) + 8, lx = x - w / 2, ly = y + 9;
        if (lx < 2)
            lx = 2;
        if (lx + w > SW - 2)
            lx = SW - 2 - w;
        if (ly + 11 > 16 + MAP_H)
            ly = y - 20;
        panel(s, lx, ly, w, 11, 3, DARK, WHITE);
        text(s, lx + 4, ly + 2, base, WHITE, 1);
    }
    // the chosen place, under the map
    fill(s, 0, 16 + MAP_H, SW, SH - 16 - MAP_H, CARD);
    fill(s, 0, 16 + MAP_H, SW, 1, LINE);
    if (!cur) {
        text_wrap(s, 8, 16 + MAP_H + 6, SW - 16, "Not found in the wild.", MUTED, 10);
        return;
    }
    text_fit(s, 8, 16 + MAP_H + 4, cur->place, INK, 1, SW - 16);
    char line[96];
    snprintf(line, sizeof(line), "%s%s%s", cur->detail, cur->phase[0] ? " - " : "", cur->phase);
    text_fit(s, 8, 16 + MAP_H + 14, line, MUTED, 1, SW - 16);
    if (cur->note[0])
        text_wrap(s, 8, 16 + MAP_H + 24, SW - 16, cur->note, INK, 9);
    else if (cur->region == '-')
        text(s, 8, 16 + MAP_H + 24, "Not on the map.", MUTED, 1);
}

static void dex_top_evo(Screen *s)
{
    char right[64];
    snprintf(right, sizeof(right), "#%04d %s", dent->m.dex, dent->m.name);
    header(s, right);
    if (!dent->nevo) {
        panel(s, 87, 30, 82, 82, 2, CARD, LINE);
        draw_big(s, 88, 31, 2, dent->m.dex, 0, dent->m.name);
        text_center(s, SW / 2, 124, "Does not evolve.", MUTED, 1);
        return;
    }
    const DexEvo *v = &dent->evo[evo_sel];
    for (int side = 0; side < 2; side++) {
        int x = side ? 168 : 6, dexn = side ? v->bdex : v->adex;
        const char *name = side ? v->bname : v->aname;
        const char *k = side ? v->bk : v->ak;
        panel(s, x, 22, 82, 82, 2, CARD, strcmp(k, dent->m.k) == 0 ? ACCENT : LINE);
        draw_big(s, x + 1, 23, 2, dexn, 0, name);
        text_center(s, x + 41, 108, name, INK, 1);
    }
    text_center(s, SW / 2, 52, "\x10", ACCENT, 2);
    panel(s, 6, 124, SW - 12, 46, 3, CARD, LINE);
    text_wrap(s, 14, 130, SW - 28, v->how, INK, 11);
    char hint[80];
    const char *other = strcmp(v->bk, dent->m.k) == 0 ? v->aname : v->bname;
    snprintf(hint, sizeof(hint), "A: open %s   B: back to the list", other);
    text(s, 6, 180, hint, MUTED, 1);
}

static void render_top(void)
{
    Screen *s = &scr_top;
    fill(s, 0, 0, SW, SH, PAPER);
    char right[64] = "";
    if (state == S_MAIN && connected)
        snprintf(right, sizeof(right), "%s  ID %s", st->trainer, st->tid);
    header(s, right);

    if (state == S_PICK) {
        text(s, 10, 26, "Pick a save", INK, 2);
        text_wrap(s, 10, 50, SW - 20,
                  "Choose the game whose Pokemon you want to manage. The DSi joins your Wi-Fi and works with "
                  "TamaPoke Link on your Mac, which also trades with the Apple Watch.", MUTED, 11);
        text_wrap(s, 10, 108, SW - 20, "Pokemon Boundless Black 2 saves work.", INK, 11);
        if (!cfg.token[0])
            text_wrap(s, 10, 128, SW - 20, "Not set up yet: put this SD card in your Mac and run "
                                           "python3 link/server.py --ds-setup", ACCENT, 11);
        text(s, 10, 178, "A choose   START exit", MUTED, 1);
        return;
    }
    if (state == S_WIFI) {
        const char *detail = "";
        plat_wifi(&detail);
        top_note(s, 26, "Joining Wi-Fi", detail);
        text_wrap(s, 10, 100, SW - 20,
                  "The DSi uses its own Internet settings (System Settings > Internet). WPA2 networks go in "
                  "Advanced Setup, connections 4 to 6. The Mac must be on the same network.", MUTED, 11);
        text(s, 10, 178, "B back", MUTED, 1);
        return;
    }
    if (state == S_ERROR) {
        top_note(s, 26, err_title, err_text);
        return;
    }
    if (state == S_ADDR) {
        top_note(s, 26, "Mac address",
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
            top_note(s, 26, t, b);
        } else {
            top_note(s, 26, "Your party", "A on a Pokemon sends it to the watch. The party keeps at least one.");
        }
        return;
    }
    if (tab == TAB_WATCH) {
        if (sel_watch < st->nteam) {
            top_watch(s, &st->team[sel_watch]);
            return;
        }
        top_note(s, 26, "On the watch",
                 "Open TamaPoke on the watch, swipe past your last Pokemon and tap Sync with PC. Its team shows up here.");
        return;
    }
    if (tab == TAB_MOVING) {
        if (sel_moving < moving_count()) {
            int out = sel_moving < st->nout;
            top_transit(s, out ? &st->outbox[sel_moving] : &st->inbox[sel_moving - st->nout], out);
            return;
        }
        top_note(s, 26, "Nothing moving",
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
    text(s, 10, 24, "Connected", INK, 2);
    char line[200], a[32];
    snprintf(line, sizeof(line), "Mac at %s:%d", cfg.host, cfg.port);
    text(s, 10, 46, line, MUTED, 1);
    snprintf(line, sizeof(line), "Save: %s", save_name);
    text_fit(s, 10, 58, line, MUTED, 1, SW - 20);
    int total = 0;
    for (int b = 0; b < BOXES; b++)
        total += box_count(st, b);
    int party = 0;
    for (int i = 0; i < 6; i++)
        party += st->party[i].used;
    snprintf(line, sizeof(line), "%d in the party, %d in the boxes", party, total);
    text(s, 10, 70, line, MUTED, 1);
    ago(a, sizeof(a), st->watch_ago);
    snprintf(line, sizeof(line), "Watch: %d on its team, synced %s", st->nteam, a);
    text(s, 10, 82, line, MUTED, 1);
    text_wrap(s, 10, 104, SW - 20,
              "Every change backs the save up first (tamapoke/backups on the SD card, the last 10) and reads it "
              "back after writing. SELECT refreshes, START opens the menu.", MUTED, 11);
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

static void tabs(Screen *s)
{
    fill(s, 0, 0, SW, TAB_H, DARK);
    int xs[NTABS + 1];
    tab_spans(xs);
    for (int i = 0; i < NTABS; i++) {
        if (i == tab)
            fill(s, xs[i], 0, xs[i + 1] - xs[i], TAB_H, ACCENT);
        char label[24];
        tab_label(i, label, sizeof(label));
        text_center(s, (xs[i] + xs[i + 1]) / 2, 3, label, i == tab ? WHITE : GREY, 1);
    }
}

static int blink(void)
{
    return (frame_no / 20) % 2;
}

static void card(Screen *s, int x, int y, int w, int h, int selected)
{
    if (selected) {
        panel(s, x - 2, y - 2, w + 4, h + 4, 3, ACCENT, ACCENT);
        panel(s, x, y, w, h, 2, CARD, blink() ? ACCENT : ACCENT_D);
    } else {
        panel(s, x, y, w, h, 2, CARD, LINE);
    }
}

static void party_cards(Screen *s)
{
    vgrad(s, 0, TAB_H, SW, SH - TAB_H, PAPER, RGB(228, 224, 214));
    for (int i = 0; i < 6; i++) {
        int x = 8 + (i % 2) * 124, y = TAB_H + 8 + (i / 2) * 58;
        const Mon *m = &st->party[i];
        if (!m->used) {
            panel(s, x, y, 116, 52, 2, SLOT, LINE);
            continue;
        }
        card(s, x, y, 116, 52, i == sel_party);
        if (m->egg)
            draw_egg(s, x + 6, y + 6, 40);
        else
            draw_mon(s, x + 26, y + 44, m->species, m->shiny, m->nick);
        int nx = text_fit(s, x + 52, y + 9, m->egg ? "Egg" : m->nick, INK, 1, 58);
        if (m->shiny)
            text(s, nx + 2, y + 9, "\x0f", GOLD, 1);
        if (m->egg)
            continue;
        char lv[16];
        snprintf(lv, sizeof(lv), "Lv %d", m->level);
        int lx = text(s, x + 52, y + 22, lv, MUTED, 1);
        if (m->gender != '-')
            text(s, lx + 4, y + 22, gender_glyph(m->gender), gender_col(m->gender), 1);
        if (!m->can_send)
            text(s, x + 52, y + 35, "stays", GREY, 1);
    }
}

// The box wallpaper (a gradient with soft diagonal stripes), drawn once.
static px *box_wallpaper;

static void box_grid(Screen *s)
{
    px *dst = &s->p[TAB_H * SW];
    if (!box_wallpaper && (box_wallpaper = malloc(sizeof(px) * SW * (SH - TAB_H))) != NULL) {
        vgrad(s, 0, TAB_H, SW, SH - TAB_H, TEAL_A, TEAL_B);
        for (int y = TAB_H + 16; y < SH; y++)
            for (int x = (y * 3) % 24; x < SW; x += 24)
                for (int k = 0; k < 6 && x + k < SW; k++) {
                    px *p = &s->p[y * SW + x + k];
                    *p = (px)(0x8000 | ((((*p & 31) + 2) > 31 ? 31 : (*p & 31) + 2)) |
                              ((((*p >> 5) & 31) + 2 > 31 ? 31 : ((*p >> 5) & 31) + 2) << 5) |
                              ((((*p >> 10) & 31) + 2 > 31 ? 31 : ((*p >> 10) & 31) + 2) << 10));
                }
        memcpy(box_wallpaper, dst, sizeof(px) * SW * (SH - TAB_H));
    }
    if (box_wallpaper)
        memcpy(dst, box_wallpaper, sizeof(px) * SW * (SH - TAB_H));
    else
        vgrad(s, 0, TAB_H, SW, SH - TAB_H, TEAL_A, TEAL_B);
    // the box name, with arrows
    fill(s, 0, TAB_H, SW, 16, TEAL_D);
    text(s, 8, TAB_H + 4, "\x11", WHITE, 1);
    text_right(s, SW - 8, TAB_H + 4, "\x10", WHITE, 1);
    char t[48];
    snprintf(t, sizeof(t), "%s  %d/30", st->box_names[box][0] ? st->box_names[box] : "BOX", box_count(st, box));
    text_center(s, SW / 2, TAB_H + 4, t, WHITE, 1);

    for (int i = 0; i < BOX_SLOTS; i++) {
        int c = i % 6, r = i / 6;
        int x = 8 + c * 40, y = TAB_H + 17 + r * 32;
        const Mon *m = &st->boxes[box][i];
        int selected = i == sel_box;
        if (selected) {
            panel(s, x + 1, y, 38, 32, 3, blink() ? ACCENT : ACCENT_D, ACCENT);
        }
        if (m->used) {
            if (m->egg)
                draw_egg(s, x + 6, y + 2, SMALL);
            else
                draw_mon(s, x + 20, y + 30, m->species, m->shiny, m->nick);
            if (m->shiny)
                text(s, x + 30, y + 1, "\x0f", GOLD, 1);
        } else {
            blend_fill(s, x + 6, y + 2, SMALL, SMALL, TEAL_L, 6);
        }
    }
}

static void watch_cards(Screen *s)
{
    vgrad(s, 0, TAB_H, SW, SH - TAB_H, PAPER, RGB(228, 224, 214));
    if (!st->nteam) {
        text_wrap(s, 16, 40, SW - 32, "Nothing from the watch yet. On the watch: swipe past your last Pokemon "
                                       "and tap Sync with PC.", MUTED, 11);
        return;
    }
    for (int i = 0; i < 6; i++) {
        int x = 8 + (i % 2) * 124, y = TAB_H + 8 + (i / 2) * 58;
        if (i >= st->nteam) {
            panel(s, x, y, 116, 52, 2, SLOT, LINE);
            continue;
        }
        const WatchMon *w = &st->team[i];
        card(s, x, y, 116, 52, i == sel_watch);
        if (w->egg)
            draw_egg(s, x + 6, y + 6, 40);
        else
            draw_mon(s, x + 26, y + 44, w->species, w->shiny, w->name);
        text_fit(s, x + 52, y + 9, w->egg ? "Egg" : w->name, INK, 1, 60);
        char lv[16];
        snprintf(lv, sizeof(lv), "Lv %d", w->level);
        if (!w->egg)
            text(s, x + 52, y + 22, lv, MUTED, 1);
        if (w->recalled)
            text(s, x + 52, y + 35, "to the PC", ACCENT, 1);
        else if (w->from_save)
            text(s, x + 52, y + 35, "from save", GREY, 1);
    }
}

static void moving_list(Screen *s)
{
    fill(s, 0, TAB_H, SW, SH - TAB_H, PAPER);
    int n = moving_count();
    if (!n) {
        text_wrap(s, 16, 40, SW - 32, "Nothing on the way. Send a Pokemon from PARTY or BOXES, or from the "
                                       "watch (Status > Send to PC).", MUTED, 11);
        return;
    }
    // rows of 34 px under two section labels; scroll to keep the selection visible
    int rows_visible = 4, top = sel_moving >= rows_visible ? sel_moving - rows_visible + 1 : 0;
    int y = TAB_H + 4;
    int shown_out_label = 0, shown_in_label = 0;
    for (int i = top; i < n && y < SH - 20; i++) {
        int out = i < st->nout;
        if (out && !shown_out_label) {
            text(s, 8, y, "TO THE WATCH", MUTED, 1);
            y += 11;
            shown_out_label = 1;
        }
        if (!out && !shown_in_label) {
            text(s, 8, y, "BACK FROM THE WATCH", MUTED, 1);
            y += 11;
            shown_in_label = 1;
        }
        const Transit *t = out ? &st->outbox[i] : &st->inbox[i - st->nout];
        card(s, 8, y, SW - 16, 32, i == sel_moving);
        draw_mon(s, 26, y + 31, t->species, t->shiny, t->name);
        int nx = text_fit(s, 44, y + 6, t->name, INK, 1, 120);
        if (t->shiny)
            text(s, nx + 3, y + 6, "\x0f", GOLD, 1);
        char line[64];
        snprintf(line, sizeof(line), "Lv %d  %s", t->level, t->species_name);
        text_fit(s, 44, y + 18, line, MUTED, 1, 120);
        const char *act = t->reserved ? "busy" : out ? "Put back" : "Put in box";
        int bw = text_w(act, 1) + 12;
        panel(s, SW - 14 - bw, y + 9, bw, 14, 3, t->reserved ? SLOT : out ? CARD : ACCENT, t->reserved ? LINE : ACCENT);
        text(s, SW - 8 - bw, y + 12, act, t->reserved ? GREY : out ? ACCENT : WHITE, 1);
        y += 36;
    }
    if (st->nin > 1)
        text_right(s, SW - 8, SH - 12, "X: put all in boxes", MUTED, 1);
}

static void log_list(Screen *s)
{
    fill(s, 0, TAB_H, SW, SH - TAB_H, PAPER);
    if (!st->nlog) {
        text(s, 16, 40, "Nothing yet.", MUTED, 1);
        return;
    }
    int y = TAB_H + 6;
    for (int i = log_top; i < st->nlog && y < SH - 10; i++) {
        char a[32];
        ago(a, sizeof(a), st->log[i].ago);
        text(s, 8, y, a, MUTED, 1);
        y = text_wrap(s, 70, y, SW - 78, st->log[i].text, INK, 10) + 4;
    }
}

static void pick_list(Screen *s)
{
    fill(s, 0, 0, SW, SH, PAPER);
    fill(s, 0, 0, SW, TAB_H, DARK);
    text(s, 6, 3, "SAVES ON THE SD CARD", GREY, 1);
    if (!nsaves) {
        text_wrap(s, 16, 40, SW - 32, "No saves found. Games keep them as .sav files (TWiLight Menu++: "
                                       "roms/nds/saves).", MUTED, 11);
        return;
    }
    for (int i = pick_top, row = 0; i < nsaves && row < 7; i++, row++) {
        int y = TAB_H + 4 + row * 25;
        card(s, 6, y, SW - 12, 22, i == pick_sel);
        text_fit(s, 12, y + 3, saves[i].name, INK, 1, SW - 24);
        char where[256];
        snprintf(where, sizeof(where), "%s", saves[i].path);
        char *slash = strrchr(where, '/');
        if (slash)
            *slash = '\0';
        if (strcmp(saves[i].path, cfg.save) == 0)
            strncat(where, "  (last used)", sizeof(where) - strlen(where) - 1);
        text_fit(s, 12, y + 12, where, MUTED, 1, SW - 24);
    }
    if (pick_top > 0)
        text_right(s, SW - 4, 3, "\x1e", GREY, 1);
    if (pick_top + 7 < nsaves)
        text_right(s, SW - 14, 3, "\x1f", GREY, 1);
}

static void wifi_screen(Screen *s)
{
    fill(s, 0, 0, SW, SH, PAPER);
    const char *detail = "";
    int w = plat_wifi(&detail);
    int k = (int)(frame_no / 8 % 4);
    for (int i = 0; i < 3; i++)   // a Wi-Fi fan, lighting up in turn
        panel(s, 128 - 12 - i * 12, 70 - i * 10, 24 + i * 24, 6, 2, (w == WIFI_JOINING && i < k) ? ACCENT : LINE, LINE);
    text_center(s, 128, 96, w == WIFI_FAILED ? "Couldn't join the Wi-Fi" : "Joining the Wi-Fi...", INK, 1);
    if (w == WIFI_FAILED)
        text_center(s, 128, 120, "A try again   B back", MUTED, 1);
}

static const char *ERR_LABELS[] = { "Try again", "Change the Mac address", "Choose another save", "Exit" };

static void error_screen(Screen *s)
{
    fill(s, 0, 0, SW, SH, PAPER);
    for (int i = 0; i < nerr_opts; i++) {
        int y = 30 + i * 30;
        card(s, 28, y, 200, 24, i == err_sel);
        text_center(s, 128, y + 8, ERR_LABELS[err_opts[i]], INK, 1);
    }
}

static const char *ADDR_KEYS[] = { "1", "2", "3", "4", "5", "6", "7", "8", "9", ".", "0", "\x11", "Find", "OK", "Cancel" };

static void addr_screen(Screen *s)
{
    fill(s, 0, 0, SW, SH, PAPER);
    panel(s, 16, 8, SW - 32, 22, 3, CARD, LINE);
    char shown[80];
    snprintf(shown, sizeof(shown), "%s%s", addr_buf, blink() ? "_" : "");
    text(s, 24, 15, shown, INK, 1);
    for (int i = 0; i < 15; i++) {
        int c = i % 3, r = i / 3;
        int x = 40 + c * 60, y = 38 + r * 30;
        card(s, x, y, 54, 26, i == addr_sel);
        text_center(s, x + 27, y + 9, ADDR_KEYS[i], i >= 12 ? ACCENT : INK, 1);
    }
}

static void modal_draw(Screen *s)
{
    if (modal.kind == M_NONE)
        return;
    blend_fill(s, 0, 0, SW, SH, DARK, 9);
    if (modal.kind == M_MENU) {
        int h = 24 + modal.nopt * 24;
        int y0 = (SH - h) / 2;
        panel(s, 40, y0, 176, h, 3, CARD, DARK);
        text_center(s, 128, y0 + 8, modal.title, INK, 1);
        for (int i = 0; i < modal.nopt; i++) {
            int y = y0 + 22 + i * 24;
            card(s, 52, y, 152, 20, i == modal.sel);
            text_center(s, 128, y + 6, modal.opts[i], i == 3 ? ACCENT : INK, 1);
        }
        return;
    }
    panel(s, 12, 30, SW - 24, 132, 3, CARD, DARK);
    text_fit(s, 22, 40, modal.title, INK, 1, SW - 44);
    fill(s, 22, 52, SW - 44, 1, LINE);
    text_wrap(s, 22, 58, SW - 44, modal.body, MUTED, 11);
    for (int i = 0; i < modal.nopt; i++) {
        int w = modal.nopt == 1 ? 96 : 100;
        int x = modal.nopt == 1 ? 80 : 22 + i * 112;
        int y = 136;
        int primary = i == 0 && modal.kind == M_CONFIRM;
        if (i == modal.sel)
            panel(s, x - 2, y - 2, w + 4, 22, 3, ACCENT, ACCENT);
        panel(s, x, y, w, 18, 3, primary ? ACCENT : CARD, primary ? ACCENT : LINE);
        char label[48];
        snprintf(label, sizeof(label), "%s %s", i == 0 ? "A" : "B", modal.opts[i]);
        text_center(s, x + w / 2, y + 5, label, primary ? WHITE : INK, 1);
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
        int w = text_w(toast_msg, 1) + 16;
        if (w > SW - 8)
            w = SW - 8;
        panel(s, (SW - w) / 2, SH - 22, w, 18, 3, DARK, toast_col);
        text_fit(s, (SW - w) / 2 + 8, SH - 17, toast_msg, WHITE, 1, w - 16);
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
        int w = modal.nopt == 1 ? 96 : 100, x = modal.nopt == 1 ? 80 : 22 + i * 112;
        if (hit(in, x, 136, w, 18)) {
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
    if (pick_sel >= pick_top + 7)
        pick_top = pick_sel - 6;
    int act = (in->down & K_A) != 0;
    for (int i = pick_top, row = 0; i < nsaves && row < 7; i++, row++)
        if (hit(in, 6, TAB_H + 4 + row * 25, SW - 12, 22)) {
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
