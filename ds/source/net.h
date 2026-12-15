// A small HTTP/1.0 client (POST only) and the "where is the Mac?" broadcast.
// Plain BSD sockets: the same code runs on the DSi (DSWiFi's lwIP) and on a Mac.
#pragma once
#include <stddef.h>

enum {
    NET_EADDR = -1,     // not an address
    NET_ECONNECT = -2,  // nobody answers there
    NET_ETIMEOUT = -3,
    NET_EIO = -4,
    NET_ENOMEM = -5,
    NET_EPROTO = -6,    // not an HTTP answer
};

// done/total bytes; sending = 1 while the request goes out, 0 for the answer.
typedef void (*NetProgress)(void *ctx, size_t done, size_t total, int sending);

// POST body to http://host:port/path with the app's token. On success returns
// the HTTP status and *resp (malloc'd, NUL-terminated, *resp_len bytes).
int http_post(const char *host, int port, const char *path, const char *token,
              const void *body, size_t len, char **resp, size_t *resp_len,
              NetProgress progress, void *ctx);

// Broadcast on the local network and wait for TamaPoke Link to answer.
// 0 and the Mac's address, or a NET_E* code.
int net_discover(int port, char *ip, size_t ipsz, int *found_port);

const char *net_error(int code);

// Percent-encode a query value.
void url_encode(char *dst, size_t n, const char *src);
