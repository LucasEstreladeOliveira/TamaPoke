#import <Foundation/Foundation.h>
#include "Preferences.h"

static NSUserDefaults *store() { return NSUserDefaults.standardUserDefaults; }
static NSString *ns(const std::string &s) { return [NSString stringWithUTF8String:s.c_str()]; }

bool Preferences::begin(const char *name, bool) {
  ns_ = name ? name : "tamapoke";
  return true;
}

bool Preferences::clear() {
  NSString *prefix = ns("nvs." + ns_ + ".");
  for (NSString *k in store().dictionaryRepresentation.allKeys)
    if ([k hasPrefix:prefix]) [store() removeObjectForKey:k];
  return true;
}

bool Preferences::isKey(const char *k) { return [store() objectForKey:ns(key(k))] != nil; }

bool Preferences::remove(const char *k) {
  [store() removeObjectForKey:ns(key(k))];
  return true;
}

size_t Preferences::putNumber(const char *k, long long v) {
  [store() setObject:@(v) forKey:ns(key(k))];
  return 1;
}

long long Preferences::getNumber(const char *k, long long def) {
  id v = [store() objectForKey:ns(key(k))];
  return [v isKindOfClass:NSNumber.class] ? [(NSNumber *)v longLongValue] : def;
}

size_t Preferences::putBool(const char *k, bool v) { return putNumber(k, v); }
size_t Preferences::putUChar(const char *k, uint8_t v) { return putNumber(k, v); }
size_t Preferences::putChar(const char *k, int8_t v) { return putNumber(k, v); }
size_t Preferences::putShort(const char *k, int16_t v) { return putNumber(k, v); }
size_t Preferences::putUShort(const char *k, uint16_t v) { return putNumber(k, v); }
size_t Preferences::putInt(const char *k, int32_t v) { return putNumber(k, v); }
size_t Preferences::putUInt(const char *k, uint32_t v) { return putNumber(k, v); }

bool Preferences::getBool(const char *k, bool def) { return getNumber(k, def) != 0; }
uint8_t Preferences::getUChar(const char *k, uint8_t def) { return (uint8_t)getNumber(k, def); }
int8_t Preferences::getChar(const char *k, int8_t def) { return (int8_t)getNumber(k, def); }
int16_t Preferences::getShort(const char *k, int16_t def) { return (int16_t)getNumber(k, def); }
uint16_t Preferences::getUShort(const char *k, uint16_t def) { return (uint16_t)getNumber(k, def); }
int32_t Preferences::getInt(const char *k, int32_t def) { return (int32_t)getNumber(k, def); }
uint32_t Preferences::getUInt(const char *k, uint32_t def) { return (uint32_t)getNumber(k, def); }

size_t Preferences::putBytes(const char *k, const void *v, size_t len) {
  [store() setObject:[NSData dataWithBytes:v length:len] forKey:ns(key(k))];
  return len;
}

size_t Preferences::getBytes(const char *k, void *buf, size_t maxLen) {
  id v = [store() objectForKey:ns(key(k))];
  if (![v isKindOfClass:NSData.class]) return 0;
  NSData *d = v;
  size_t n = MIN((size_t)d.length, maxLen);  // an older, shorter bitmap fills the front
  memcpy(buf, d.bytes, n);
  return n;
}

size_t Preferences::getBytesLength(const char *k) {
  id v = [store() objectForKey:ns(key(k))];
  return [v isKindOfClass:NSData.class] ? (size_t)((NSData *)v).length : 0;
}

void Preferences::moveNamespace(const char *from, const char *to) {
  NSString *src = ns(std::string("nvs.") + from + ".");
  NSString *dst = ns(std::string("nvs.") + to + ".");
  NSDictionary *all = store().dictionaryRepresentation;
  for (NSString *k in all.allKeys)
    if ([k hasPrefix:dst]) [store() removeObjectForKey:k];
  for (NSString *k in all.allKeys) {
    if (![k hasPrefix:src]) continue;
    [store() setObject:all[k] forKey:[dst stringByAppendingString:[k substringFromIndex:src.length]]];
    [store() removeObjectForKey:k];
  }
}

size_t Preferences::putString(const char *k, const char *v) {
  [store() setObject:[NSString stringWithUTF8String:v ? v : ""] forKey:ns(key(k))];
  return strlen(v ? v : "");
}

size_t Preferences::getString(const char *k, char *buf, size_t maxLen) {
  if (!maxLen) return 0;
  id v = [store() objectForKey:ns(key(k))];
  if (![v isKindOfClass:NSString.class]) { buf[0] = 0; return 0; }
  const char *s = [(NSString *)v UTF8String];
  strncpy(buf, s, maxLen - 1);
  buf[maxLen - 1] = 0;
  return strlen(buf);
}
