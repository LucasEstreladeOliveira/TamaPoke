// Software drawing into two 256x192 15-bit framebuffers in RAM (top and bottom
// screen). The DSi build copies them to the screens' bitmap backgrounds; the
// Mac test harness writes them out as PNGs.
#pragma once
#include <stdint.h>

#define SW 256
#define SH 192

typedef uint16_t px;
typedef struct {
    px p[SW * SH];
} Screen;

extern Screen scr_top, scr_bot;

// 8-bit RGB -> DS colour (bit 15 = opaque, as bitmap backgrounds need)
#define RGB(r, g, b) ((px)(0x8000 | ((r) >> 3) | (((g) >> 3) << 5) | (((b) >> 3) << 10)))

void fill(Screen *s, int x, int y, int w, int h, px c);
void frame(Screen *s, int x, int y, int w, int h, px c);
void panel(Screen *s, int x, int y, int w, int h, int r, px fillc, px border);   // rounded
void vgrad(Screen *s, int x, int y, int w, int h, px top, px bottom);
void blend_fill(Screen *s, int x, int y, int w, int h, px c, int alpha);       // alpha 0..16
// A window like the games' menus: a rim, a fill whose top half is `top` and bottom half
// `bottom`, and a 1 px `line` just inside the rim.
void window(Screen *s, int x, int y, int w, int h, px top, px bottom, px rim, px line);
// A panel like the games' party menu: corners cut at 45° (deeper at the top left and
// bottom right), a dark `edge`, a bright `rim`, a `line` inside it, and a fill that
// fades from `top` to `bottom` with a lighter facet across its left part.
void plate(Screen *s, int x, int y, int w, int h, px top, px bottom, px edge, px rim, px line);
// Just the outline of that shape, 1 px.
void plate_outline(Screen *s, int x, int y, int w, int h, px c);
// Diagonal stripes (rising to the right) of colour c, `thick` px every `gap` px.
void stripes(Screen *s, int x, int y, int w, int h, px c, int gap, int thick);

// Proportional text from the 6x8 font; scale 1 or 2. Returns the x after it.
int text(Screen *s, int x, int y, const char *str, px c, int scale);
int text_w(const char *str, int scale);
// The same with a 1 px shadow down and to the right.
int text_sh(Screen *s, int x, int y, const char *str, px c, px shadow, int scale);
int text_fit_sh(Screen *s, int x, int y, const char *str, px c, px shadow, int scale, int max_w);
// Fit in max_w, ending in "..." if cut.
int text_fit(Screen *s, int x, int y, const char *str, px c, int scale, int max_w);
void text_center(Screen *s, int cx, int y, const char *str, px c, int scale);
void text_right(Screen *s, int rx, int y, const char *str, px c, int scale);
// Word-wrapped; returns the y after the last line.
int text_wrap(Screen *s, int x, int y, int w, const char *str, px c, int line_h);
int text_wrap_sh(Screen *s, int x, int y, int w, const char *str, px c, px shadow, int line_h);
// The height text_wrap would take, drawing nothing.
int text_wrap_h(int w, const char *str, int line_h);

// A box with pointed ends (like the games' move buttons): a 1 px border, a fill
// that fades from top to bottom colour, ends `depth` px deep.
void chevron(Screen *s, int x, int y, int w, int h, int depth, px top, px bottom, px border);
px mix(px a, px b, int t, int n);   // a..b at t/n

// Opaque pixels of a w x h image (bit 15 = drawn), scaled up by `scale`.
void blit(Screen *s, int x, int y, const uint16_t *img, int w, int h, int scale);
