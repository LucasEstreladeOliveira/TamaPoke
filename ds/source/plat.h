// What the portable parts of the app (net, store, link, ui, app) need from the
// platform: the DSi build implements it in main.c, the Mac test harness in
// ds/test/host.c.
#pragma once
#include <stdint.h>

uint32_t plat_ms(void);     // a clock in milliseconds
void plat_yield(void);      // let Wi-Fi run while waiting (DSi), or nap (Mac)

// Wi-Fi, as the app sees it
enum { WIFI_JOINING, WIFI_READY, WIFI_FAILED };
int plat_wifi(const char **detail);   // state, and a short line for the screen
void plat_wifi_retry(void);
