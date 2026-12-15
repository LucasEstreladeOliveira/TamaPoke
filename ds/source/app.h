// TamaPoke Link for DSi: the screens and what the buttons do. Portable: main.c
// runs it on the DSi, ds/test/host.c on a Mac (against the real server).
#pragma once
#include <stdint.h>

// Buttons, with libnds's bit values so keysDown() can be passed as is.
#define K_A (1u << 0)
#define K_B (1u << 1)
#define K_SELECT (1u << 2)
#define K_START (1u << 3)
#define K_RIGHT (1u << 4)
#define K_LEFT (1u << 5)
#define K_UP (1u << 6)
#define K_DOWN (1u << 7)
#define K_R (1u << 8)
#define K_L (1u << 9)
#define K_X (1u << 10)
#define K_Y (1u << 11)

typedef struct {
    uint32_t down;      // pressed this frame
    uint32_t repeat;    // pressed this frame, or held long enough to repeat
    int touch;          // the pen touched the bottom screen this frame
    int tx, ty;
} Input;

void app_init(const char *root);
// One frame. Returns 1 when the screens changed, 0 if not, -1 to quit.
int app_frame(const Input *in);

// Implemented by the platform: show the screens now (used while waiting on
// the network, so progress shows up).
void plat_present(void);
