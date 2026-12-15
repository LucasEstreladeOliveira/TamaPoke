// Minimal Arduino.h for running the TamaPoke game logic (pet.cpp) on watchOS.
// Only what pet.cpp uses. millis() is "time the app has been on screen", so the
// time the app spends suspended is applied by Pet::syncClock() as offline time.
#pragma once
#include <stdint.h>
#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

uint32_t millis();
void tpClockSetActive(bool active);  // freeze / resume millis()

long random(long howbig);                 // [0, howbig)
long random(long howsmall, long howbig);  // [howsmall, howbig)
void randomSeed(unsigned long seed);

struct WatchSerial {
  int printf(const char *fmt, ...);
  void print(const char *s);
  void println(const char *s);
  void begin(unsigned long) {}
};
extern WatchSerial Serial;

template <class T> static inline T min(T a, T b) { return a < b ? a : b; }
template <class T> static inline T max(T a, T b) { return a > b ? a : b; }
