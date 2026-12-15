#include "link.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static void copy(char *dst, size_t n, const char *src)
{
    snprintf(dst, n, "%s", src ? src : "");
}

// Split a line at tabs, in place. Returns the number of fields.
static int fields(char *line, char **f, int max)
{
    int n = 0;
    f[n++] = line;
    for (char *p = line; *p && n < max; p++) {
        if (*p == '\t') {
            *p = '\0';
            f[n++] = p + 1;
        }
    }
    return n;
}

static void six(short *dst, const char *s)
{
    for (int i = 0; i < 6; i++) {
        dst[i] = (short)strtol(s, (char **)&s, 10);
        if (*s == ',')
            s++;
    }
}

// The Mac's record for one Pokémon in the save (ds_mon in server.py).
static void parse_mon(Mon *m, char **f, int n)
{
    memset(m, 0, sizeof(*m));
    if (n < 21)
        return;
    m->used = 1;
    m->species = (short)atoi(f[0]);
    copy(m->species_name, sizeof(m->species_name), f[1]);
    copy(m->nick, sizeof(m->nick), f[2]);
    m->level = (short)atoi(f[3]);
    m->shiny = (uint8_t)atoi(f[4]);
    m->gender = f[5][0] ? f[5][0] : '-';
    m->egg = (uint8_t)atoi(f[6]);
    m->can_send = (uint8_t)atoi(f[7]);
    copy(m->reason, sizeof(m->reason), f[8]);
    copy(m->nature, sizeof(m->nature), f[9]);
    m->nat_up = (signed char)atoi(f[10]);
    m->nat_down = (signed char)atoi(f[11]);
    copy(m->ability, sizeof(m->ability), f[12]);
    copy(m->item, sizeof(m->item), f[13]);
    copy(m->ot, sizeof(m->ot), f[14]);
    m->exp = (uint32_t)strtoul(f[15], NULL, 10);
    char *mv = f[16];
    while (*mv && m->nmoves < 4) {
        char *bar = strchr(mv, '|');
        if (bar)
            *bar = '\0';
        // name^type^pp^max PP
        char *k = strchr(mv, '^');
        int type = -1, pp = 0, max = 0;
        if (k) {
            *k = '\0';
            sscanf(k + 1, "%d^%d^%d", &type, &pp, &max);
        }
        int i = m->nmoves++;
        copy(m->moves[i], sizeof(m->moves[0]), mv);
        m->move_type[i] = (signed char)(type < -1 || type > 120 ? -1 : type);
        m->move_pp[i] = (uint8_t)(pp < 0 ? 0 : pp > 255 ? 255 : pp);
        m->move_max[i] = (uint8_t)(max < 0 ? 0 : max > 255 ? 255 : max);
        if (!bar)
            break;
        mv = bar + 1;
    }
    six(m->base, f[17]);
    six(m->ivs, f[18]);
    six(m->evs, f[19]);
    six(m->stats, f[20]);
}

static void parse_transit(Transit *t, char **f, int n, int inbox)
{
    memset(t, 0, sizeof(*t));
    if (n < 7)
        return;
    copy(t->id, sizeof(t->id), f[1]);
    copy(t->name, sizeof(t->name), f[2]);
    copy(t->species_name, sizeof(t->species_name), f[3]);
    t->level = (short)atoi(f[4]);
    t->shiny = (uint8_t)atoi(f[5]);
    if (inbox) {   // I id name speciesName level shiny fromSave reserved species
        t->from_save = (uint8_t)atoi(f[6]);
        t->reserved = n > 7 ? (uint8_t)atoi(f[7]) : 0;
        t->species = n > 8 ? (short)atoi(f[8]) : 0;
    } else {       // O id name speciesName level shiny reserved species
        t->reserved = (uint8_t)atoi(f[6]);
        t->species = n > 7 ? (short)atoi(f[7]) : 0;
    }
}

int link_parse(LinkState *st, char *text, int parts, const char **first, char *err, size_t errsz)
{
    char *line = text, *f[32];
    if (err && errsz)
        err[0] = '\0';
    if (!text || strncmp(text, "OK", 2) != 0) {
        if (err) {
            const char *msg = text && strncmp(text, "ERR\t", 4) == 0 ? text + 4 : "The Mac's answer didn't make sense.";
            snprintf(err, errsz, "%s", msg);
            char *nl = strchr(err, '\n');
            if (nl)
                *nl = '\0';
        }
        return -1;
    }
    if (parts & LINK_SAVE) {
        memset(st->party, 0, sizeof(st->party));
        memset(st->boxes, 0, sizeof(st->boxes));
        memset(st->box_names, 0, sizeof(st->box_names));
        st->trainer[0] = st->tid[0] = '\0';
    }
    if (parts & LINK_LINK) {
        st->watch_ago = -1;
        st->nteam = st->nout = st->nin = st->nlog = 0;
    }
    int lineno = 0;
    while (line && *line) {
        char *next = strchr(line, '\n');
        if (next)
            *next++ = '\0';
        size_t len = strlen(line);
        if (len && line[len - 1] == '\r')
            line[len - 1] = '\0';
        if (lineno++ == 0) {
            if (first)
                *first = line[2] == '\t' ? line + 3 : line + 2;
            line = next;
            continue;
        }
        int n = fields(line, f, 32);
        char k = f[0][0];
        if ((parts & LINK_SAVE) && k == 'T' && n >= 3) {
            copy(st->trainer, sizeof(st->trainer), f[1]);
            copy(st->tid, sizeof(st->tid), f[2]);
        } else if ((parts & LINK_SAVE) && k == 'P' && n >= 3) {
            int i = atoi(f[1]);
            if (i >= 0 && i < 6)
                parse_mon(&st->party[i], f + 2, n - 2);
        } else if ((parts & LINK_SAVE) && k == 'B' && n >= 4) {
            int b = atoi(f[1]), s = atoi(f[2]);
            if (b >= 0 && b < BOXES && s >= 0 && s < BOX_SLOTS)
                parse_mon(&st->boxes[b][s], f + 3, n - 3);
        } else if ((parts & LINK_SAVE) && k == 'N' && n >= 3) {
            int b = atoi(f[1]);
            if (b >= 0 && b < BOXES)
                copy(st->box_names[b], sizeof(st->box_names[b]), f[2]);
        } else if ((parts & LINK_LINK) && k == 'S' && n >= 2) {
            st->watch_ago = atoi(f[1]);
        } else if ((parts & LINK_LINK) && k == 'M' && n >= 10 && st->nteam < 6) {
            WatchMon *w = &st->team[st->nteam++];
            memset(w, 0, sizeof(*w));
            w->slot = (short)atoi(f[1]);
            w->species = (short)atoi(f[2]);
            copy(w->name, sizeof(w->name), f[3]);
            copy(w->species_name, sizeof(w->species_name), f[4]);
            w->level = (short)atoi(f[5]);
            w->shiny = (uint8_t)atoi(f[6]);
            w->egg = (uint8_t)atoi(f[7]);
            w->from_save = (uint8_t)atoi(f[8]);
            w->recalled = (uint8_t)atoi(f[9]);
        } else if ((parts & LINK_LINK) && k == 'O' && st->nout < MAX_TRANSIT) {
            parse_transit(&st->outbox[st->nout++], f, n, 0);
        } else if ((parts & LINK_LINK) && k == 'I' && st->nin < MAX_TRANSIT) {
            parse_transit(&st->inbox[st->nin++], f, n, 1);
        } else if ((parts & LINK_LINK) && k == 'L' && n >= 3 && st->nlog < MAX_LOG) {
            st->log[st->nlog].ago = atoi(f[1]);
            copy(st->log[st->nlog].text, sizeof(st->log[0].text), f[2]);
            st->nlog++;
        }
        line = next;
    }
    return 0;
}

static int hexval(char c)
{
    if (c >= '0' && c <= '9')
        return c - '0';
    if (c >= 'a' && c <= 'f')
        return c - 'a' + 10;
    if (c >= 'A' && c <= 'F')
        return c - 'A' + 10;
    return -1;
}

int link_apply(char *text, uint8_t *buf, size_t size, char *op, size_t opsz, uint32_t *crc, char *err, size_t errsz)
{
    char *f[8];
    if (strncmp(text, "OK\t", 3) != 0) {
        const char *msg = strncmp(text, "ERR\t", 4) == 0 ? text + 4 : "The Mac's answer didn't make sense.";
        snprintf(err, errsz, "%s", msg);
        char *nl = strchr(err, '\n');
        if (nl)
            *nl = '\0';
        return -1;
    }
    char *line = text, *next;
    int lineno = 0, want = 0, got = 0;
    size_t want_size = 0;
    while (line && *line) {
        next = strchr(line, '\n');
        if (next)
            *next++ = '\0';
        int n = fields(line, f, 8);
        if (lineno++ == 0) {
            if (n < 5) {
                snprintf(err, errsz, "The Mac's change didn't make sense.");
                return -1;
            }
            snprintf(op, opsz, "%s", f[1]);
            *crc = (uint32_t)strtoul(f[2], NULL, 16);
            want_size = (size_t)strtoul(f[3], NULL, 10);
            want = atoi(f[4]);
            if (want_size != size) {
                snprintf(err, errsz, "The save on the card isn't the size the Mac expects.");
                return -1;
            }
        } else if (n >= 3 && f[0][0] == 'X') {
            size_t off = (size_t)strtoul(f[1], NULL, 16);
            size_t hexlen = strlen(f[2]);
            if (hexlen % 2 || off + hexlen / 2 > size) {
                snprintf(err, errsz, "A change from the Mac falls outside the save.");
                return -1;
            }
            for (size_t i = 0; i < hexlen / 2; i++) {
                int hi = hexval(f[2][2 * i]), lo = hexval(f[2][2 * i + 1]);
                if (hi < 0 || lo < 0) {
                    snprintf(err, errsz, "A change from the Mac is damaged.");
                    return -1;
                }
                buf[off + i] = (uint8_t)(hi << 4 | lo);
            }
            got++;
        }
        line = next;
    }
    if (got != want) {
        snprintf(err, errsz, "Part of the change got lost on the way (%d of %d).", got, want);
        return -1;
    }
    if (crc32_of(buf, size) != *crc) {
        snprintf(err, errsz, "The changed save doesn't check out; nothing was written.");
        return -1;
    }
    return got;
}

uint32_t crc32_update(uint32_t crc, const void *data, size_t n)
{
    static uint32_t table[256];
    static int ready;
    if (!ready) {
        for (uint32_t i = 0; i < 256; i++) {
            uint32_t c = i;
            for (int k = 0; k < 8; k++)
                c = c & 1 ? 0xEDB88320u ^ (c >> 1) : c >> 1;
            table[i] = c;
        }
        ready = 1;
    }
    const uint8_t *p = data;
    crc = ~crc;
    while (n--)
        crc = table[(crc ^ *p++) & 0xFF] ^ (crc >> 8);
    return ~crc;
}

int box_count(const LinkState *st, int box)
{
    int n = 0;
    for (int s = 0; s < BOX_SLOTS; s++)
        n += st->boxes[box][s].used;
    return n;
}

// ---- the Pokédex ----------------------------------------------------------------------

static int not_ok(char *text, char *err, size_t errsz)
{
    if (text && strncmp(text, "OK", 2) == 0)
        return 0;
    if (err && errsz) {
        snprintf(err, errsz, "%s", text && strncmp(text, "ERR\t", 4) == 0 ? text + 4 : "The Mac's answer didn't make sense.");
        char *nl = strchr(err, '\n');
        if (nl)
            *nl = '\0';
    }
    return 1;
}

// The next line of text (cut in place), or NULL at the end.
static char *next_line(char **cur)
{
    char *line = *cur;
    if (!line || !*line)
        return NULL;
    char *nl = strchr(line, '\n');
    if (nl)
        *nl++ = '\0';
    *cur = nl;
    size_t len = strlen(line);
    if (len && line[len - 1] == '\r')
        line[len - 1] = '\0';
    return line;
}

static void dex_mon(DexMon *m, char **f)
{
    copy(m->k, sizeof(m->k), f[0]);
    m->dex = (short)atoi(f[1]);
    copy(m->name, sizeof(m->name), f[2]);
    m->t1 = (signed char)atoi(f[3]);
    m->t2 = (signed char)atoi(f[4]);
    six(m->stats, f[5]);
}

int dex_parse_list(char *text, DexMon **out, int *n, char *err, size_t errsz)
{
    *out = NULL;
    *n = 0;
    if (not_ok(text, err, errsz))
        return -1;
    char *cur = text, *line = next_line(&cur), *f[16];
    int cap = atoi(line + 2 + (line[2] == '\t'));
    if (cap <= 0 || cap > 5000)
        cap = 2000;
    DexMon *list = calloc((size_t)cap, sizeof(*list));
    if (!list) {
        snprintf(err, errsz, "Not enough memory for the Pokedex.");
        return -1;
    }
    int k = 0;
    while ((line = next_line(&cur)) != NULL && k < cap) {
        if (line[0] != 'D' || fields(line, f, 16) < 8)
            continue;
        dex_mon(&list[k], f + 1);
        list[k].found = (uint8_t)atoi(f[7]);
        k++;
    }
    *out = list;
    *n = k;
    return 0;
}

int dex_parse_entry(char *text, DexEntry *e, char *err, size_t errsz)
{
    memset(e, 0, sizeof(*e));
    if (not_ok(text, err, errsz))
        return -1;
    char *cur = text, *line = next_line(&cur), *f[16];
    while ((line = next_line(&cur)) != NULL) {
        int n = fields(line, f, 16);
        if (line[0] == 'E' && n >= 9) {
            dex_mon(&e->m, f + 1);
            copy(e->abilities, sizeof(e->abilities), f[7]);
            copy(e->hidden, sizeof(e->hidden), f[8]);
        } else if (line[0] == 'V' && n >= 8 && e->nevo < DEX_EVOS) {
            DexEvo *v = &e->evo[e->nevo++];
            copy(v->ak, sizeof(v->ak), f[1]);
            v->adex = (short)atoi(f[2]);
            copy(v->aname, sizeof(v->aname), f[3]);
            copy(v->bk, sizeof(v->bk), f[4]);
            v->bdex = (short)atoi(f[5]);
            copy(v->bname, sizeof(v->bname), f[6]);
            copy(v->how, sizeof(v->how), f[7]);
        } else if (line[0] == 'W' && n >= 7 && e->nspot < DEX_SPOTS) {
            DexSpot *w = &e->spot[e->nspot++];
            w->region = f[1][0] ? f[1][0] : '-';
            w->x = (short)atoi(f[2]);
            w->y = (short)atoi(f[3]);
            copy(w->place, sizeof(w->place), f[4]);
            copy(w->detail, sizeof(w->detail), f[5]);
            copy(w->phase, sizeof(w->phase), f[6]);
            if (n >= 8)
                copy(w->note, sizeof(w->note), f[7]);
        }
    }
    return 0;
}
