#include "gfx.h"

#include <string.h>

#include "font.h"

Screen scr_top, scr_bot;

static inline void put(Screen *s, int x, int y, px c)
{
    if ((unsigned)x < SW && (unsigned)y < SH)
        s->p[y * SW + x] = c;
}

void fill(Screen *s, int x, int y, int w, int h, px c)
{
    if (x < 0) { w += x; x = 0; }
    if (y < 0) { h += y; y = 0; }
    if (x + w > SW) w = SW - x;
    if (y + h > SH) h = SH - y;
    if (w <= 0 || h <= 0)
        return;
    for (int j = 0; j < h; j++) {
        px *row = &s->p[(y + j) * SW + x];
        for (int i = 0; i < w; i++)
            row[i] = c;
    }
}

void frame(Screen *s, int x, int y, int w, int h, px c)
{
    fill(s, x, y, w, 1, c);
    fill(s, x, y + h - 1, w, 1, c);
    fill(s, x, y, 1, h, c);
    fill(s, x + w - 1, y, 1, h, c);
}

// A rounded shape: rows near the top and bottom inset by the corner's curve.
static void rounded(Screen *s, int x, int y, int w, int h, int r, px c)
{
    static const signed char inset[4][3] = { { 0 }, { 1 }, { 2, 1 }, { 3, 1, 1 } };
    if (r > 3)
        r = 3;
    for (int j = 0; j < h; j++) {
        int k = j < h - 1 - j ? j : h - 1 - j;
        int in = k < r ? inset[r][k] : 0;
        fill(s, x + in, y + j, w - 2 * in, 1, c);
    }
}

void panel(Screen *s, int x, int y, int w, int h, int r, px fillc, px border)
{
    rounded(s, x, y, w, h, r, border);
    rounded(s, x + 1, y + 1, w - 2, h - 2, r > 0 ? r - 1 : 0, fillc);
}

// A rounded shape whose rows above `split` (counted from the top) are `top`, the rest `bottom`.
static void rounded2(Screen *s, int x, int y, int w, int h, int r, int split, px top, px bottom)
{
    static const signed char inset[4][3] = { { 0 }, { 1 }, { 2, 1 }, { 3, 1, 1 } };
    if (r > 3)
        r = 3;
    for (int j = 0; j < h; j++) {
        int k = j < h - 1 - j ? j : h - 1 - j;
        int in = k >= 0 && k < r ? inset[r][k] : 0;
        fill(s, x + in, y + j, w - 2 * in, 1, y + j < split ? top : bottom);
    }
}

void window(Screen *s, int x, int y, int w, int h, px top, px bottom, px rim, px line)
{
    int split = y + h / 2;
    rounded(s, x, y, w, h, 3, rim);
    rounded2(s, x + 1, y + 1, w - 2, h - 2, 2, split, top, bottom);
    if (w > 8 && h > 8) {
        rounded(s, x + 2, y + 2, w - 4, h - 4, 1, line);
        rounded2(s, x + 3, y + 3, w - 6, h - 6, 0, split, top, bottom);
    }
}

void stripes(Screen *s, int x, int y, int w, int h, px c, int gap, int thick)
{
    for (int j = y < 0 ? 0 : y; j < y + h && j < SH; j++)
        for (int i = x < 0 ? 0 : x; i < x + w && i < SW; i++)
            if ((i + j) % gap < thick)
                s->p[j * SW + i] = c;
}

px mix(px a, px b, int t, int n)
{
    int ar = a & 31, ag = (a >> 5) & 31, ab = (a >> 10) & 31;
    int br = b & 31, bg = (b >> 5) & 31, bb = (b >> 10) & 31;
    int r = ar + (br - ar) * t / n, g = ag + (bg - ag) * t / n, bl = ab + (bb - ab) * t / n;
    return (px)(0x8000 | r | g << 5 | bl << 10);
}

void vgrad(Screen *s, int x, int y, int w, int h, px top, px bottom)
{
    for (int j = 0; j < h; j++)
        fill(s, x, y + j, w, 1, mix(top, bottom, j, h > 1 ? h - 1 : 1));
}

void blend_fill(Screen *s, int x, int y, int w, int h, px c, int alpha)
{
    for (int j = y < 0 ? 0 : y; j < y + h && j < SH; j++)
        for (int i = x < 0 ? 0 : x; i < x + w && i < SW; i++)
            s->p[j * SW + i] = mix(s->p[j * SW + i], c, alpha, 16);
}

static int glyph_w(unsigned char ch)
{
    return ch < 128 ? FONT_WIDTH[ch] : FONT_WIDTH['?'];
}

int text_w(const char *str, int scale)
{
    int w = 0;
    for (const unsigned char *p = (const unsigned char *)str; *p; p++)
        w += (glyph_w(*p) + 1) * scale;
    return w ? w - scale : 0;
}

int text(Screen *s, int x, int y, const char *str, px c, int scale)
{
    for (const unsigned char *p = (const unsigned char *)str; *p; p++) {
        unsigned char ch = *p < 128 ? *p : '?';
        const uint8_t *rows = FONT_ROWS[ch];
        int w = glyph_w(ch);
        for (int j = 0; j < 8; j++)
            for (int i = 0; i < w; i++)
                if (rows[j] >> i & 1) {
                    if (scale == 1)
                        put(s, x + i, y + j, c);
                    else
                        fill(s, x + i * scale, y + j * scale, scale, scale, c);
                }
        x += (w + 1) * scale;
    }
    return x;
}

int text_sh(Screen *s, int x, int y, const char *str, px c, px shadow, int scale)
{
    text(s, x + 1, y + 1, str, shadow, scale);
    return text(s, x, y, str, c, scale);
}

int text_fit(Screen *s, int x, int y, const char *str, px c, int scale, int max_w)
{
    if (text_w(str, scale) <= max_w)
        return text(s, x, y, str, c, scale);
    char buf[128];
    size_t n = strlen(str);
    if (n > sizeof(buf) - 4)
        n = sizeof(buf) - 4;
    while (n > 0) {
        memcpy(buf, str, n);
        strcpy(buf + n, "...");
        if (text_w(buf, scale) <= max_w)
            break;
        n--;
    }
    return text(s, x, y, n ? buf : "", c, scale);
}

int text_fit_sh(Screen *s, int x, int y, const char *str, px c, px shadow, int scale, int max_w)
{
    text_fit(s, x + 1, y + 1, str, shadow, scale, max_w);
    return text_fit(s, x, y, str, c, scale, max_w);
}

void text_center(Screen *s, int cx, int y, const char *str, px c, int scale)
{
    text(s, cx - text_w(str, scale) / 2, y, str, c, scale);
}

void text_right(Screen *s, int rx, int y, const char *str, px c, int scale)
{
    text(s, rx - text_w(str, scale), y, str, c, scale);
}

static int wrap(Screen *s, int x, int y, int w, const char *str, px c, px shadow, int line_h);

int text_wrap(Screen *s, int x, int y, int w, const char *str, px c, int line_h)
{
    return wrap(s, x, y, w, str, c, 0, line_h);
}

int text_wrap_sh(Screen *s, int x, int y, int w, const char *str, px c, px shadow, int line_h)
{
    return wrap(s, x, y, w, str, c, shadow, line_h);
}

int text_wrap_h(int w, const char *str, int line_h)
{
    return wrap(NULL, 0, 0, w, str, 0, 0, line_h);
}

// Word-wraps str; draws it when s is given (with a shadow when shadow is set); returns the y after it.
static int wrap(Screen *s, int x, int y, int w, const char *str, px c, px shadow, int line_h)
{
    char line[160];
    const char *p = str;
    while (*p) {
        if (*p == '\n') {   // an empty line
            y += line_h;
            p++;
            continue;
        }
        // take words while they fit
        size_t n = 0, last_space = 0;
        const char *q = p;
        while (*q && *q != '\n' && n < sizeof(line) - 1) {
            line[n] = *q;
            line[n + 1] = '\0';
            if (text_w(line, 1) > w)
                break;
            if (*q == ' ')
                last_space = n;
            n++;
            q++;
        }
        if (*q && *q != '\n' && last_space)
            n = last_space;
        if (n == 0)
            n = 1;   // a character wider than the line: print it anyway
        memcpy(line, p, n);
        line[n] = '\0';
        if (s && shadow)
            text_sh(s, x, y, line, c, shadow, 1);
        else if (s)
            text(s, x, y, line, c, 1);
        y += line_h;
        p += n;
        while (*p == ' ')
            p++;
        if (*p == '\n')
            p++;   // the line's own end
    }
    return y;
}

void blit(Screen *s, int x, int y, const uint16_t *img, int w, int h, int scale)
{
    for (int j = 0; j < h; j++)
        for (int i = 0; i < w; i++) {
            uint16_t c = img[j * w + i];
            if (!(c & 0x8000))
                continue;
            if (scale == 1)
                put(s, x + i, y + j, c);
            else
                fill(s, x + i * scale, y + j * scale, scale, scale, c);
        }
}

void chevron(Screen *s, int x, int y, int w, int h, int depth, px top, px bottom, px border)
{
    int span = h > 1 ? h - 1 : 1;
    for (int j = 0; j < h; j++) {
        int d = 2 * j - (h - 1);
        int in = depth * (d < 0 ? -d : d) / span;
        fill(s, x + in, y + j, w - 2 * in, 1, border);
        if (j > 0 && j < h - 1)
            fill(s, x + in + 1, y + j, w - 2 * in - 2, 1, mix(top, bottom, j - 1, h > 3 ? h - 3 : 1));
    }
}

// A row's insets in a shape with corners cut at 45°: `a` px off the top left and
// bottom right, `b` px off the other two.
static void cut_row(int j, int h, int a, int b, int *l, int *r)
{
    int up = j, down = h - 1 - j;
    int L = a - up > b - down ? a - up : b - down;
    int R = b - up > a - down ? b - up : a - down;
    *l = L > 0 ? L : 0;
    *r = R > 0 ? R : 0;
}

void plate(Screen *s, int x, int y, int w, int h, px top, px bottom, px edge, px rim, px line)
{
    int a = h >= 30 ? 7 : h >= 18 ? 5 : h >= 12 ? 4 : 2, b = a > 4 ? 2 : 1;
    for (int k = 0; k < 4 && 2 * k < h && 2 * k < w; k++) {
        int ka = a - (k * 3 + 2) / 5, kb = b - (k * 3 + 2) / 5;
        int kx = x + k, ky = y + k, kw = w - 2 * k, kh = h - 2 * k;
        if (ka < 0) ka = 0;
        if (kb < 0) kb = 0;
        for (int j = 0; j < kh; j++) {
            int l, r;
            cut_row(j, kh, ka, kb, &l, &r);
            if (k < 3) {
                fill(s, kx + l, ky + j, kw - l - r, 1, k == 0 ? edge : k == 1 ? rim : line);
                continue;
            }
            // the fill, a little lighter on a facet slanting across its left part
            px c = mix(top, bottom, j, kh > 1 ? kh - 1 : 1);
            int facet = kw * 2 / 5 + (kh - j) / 2 - l;
            if (facet > kw - l - r)
                facet = kw - l - r;
            if (facet < 0)
                facet = 0;
            fill(s, kx + l, ky + j, facet, 1, mix(c, 0xFFFF, 1, 12));
            fill(s, kx + l + facet, ky + j, kw - l - r - facet, 1, c);
        }
    }
}

void plate_outline(Screen *s, int x, int y, int w, int h, px c)
{
    int a = h >= 30 ? 7 : h >= 18 ? 5 : h >= 12 ? 4 : 2, b = a > 4 ? 2 : 1;
    for (int j = 0; j < h; j++) {
        int l, r;
        cut_row(j, h, a, b, &l, &r);
        if (j == 0 || j == h - 1) {
            fill(s, x + l, y + j, w - l - r, 1, c);
            continue;
        }
        int pl, pr;   // reach back to the row above where a cut steps in
        cut_row(j - 1, h, a, b, &pl, &pr);
        int lw = pl - l > 1 ? pl - l : 1, rw = pr - r > 1 ? pr - r : 1;
        fill(s, x + l, y + j, lw, 1, c);
        fill(s, x + w - r - rw, y + j, rw, 1, c);
    }
}
