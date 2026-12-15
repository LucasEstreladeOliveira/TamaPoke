#include "net.h"

#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#include <arpa/inet.h>
#include <netdb.h>
#include <netinet/in.h>
#include <sys/select.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <sys/types.h>

#ifdef __NDS__
#include <sys/ioctl.h>
#else
#include <fcntl.h>
#endif

#include "plat.h"

#define CONNECT_MS 6000
#define IDLE_MS 20000     // no byte either way for this long: give up
#define CHUNK 4096

// DSWiFi's lwIP is used the way its own examples use it: the request is sent on
// a blocking socket, and the answer read on a non-blocking one, polled while
// yielding to the network thread. (Non-blocking writes crashed inside lwIP on a
// DSi.) Only the connect is non-blocking with select(), so a wrong address
// doesn't hang the app.
static void set_blocking(int fd, int blocking)
{
#ifdef __NDS__
    int nb = !blocking;
    ioctl(fd, FIONBIO, (char *)&nb);
#else
    int fl = fcntl(fd, F_GETFL, 0);
    fcntl(fd, F_SETFL, blocking ? fl & ~O_NONBLOCK : fl | O_NONBLOCK);
#endif
}

static int would_block(void)
{
    return errno == EAGAIN || errno == EWOULDBLOCK || errno == EINTR || errno == EINPROGRESS || errno == 0;
}

// Wait until fd can be read (or written), yielding to the Wi-Fi meanwhile.
static int wait_ready(int fd, int for_write, uint32_t timeout_ms)
{
    uint32_t start = plat_ms();
    for (;;) {
        fd_set set;
        FD_ZERO(&set);
        FD_SET(fd, &set);
        struct timeval tv = { 0, 0 };
        int r = select(fd + 1, for_write ? NULL : &set, for_write ? &set : NULL, NULL, &tv);
        if (r > 0)
            return 0;
        if (r < 0 && errno != EINTR && errno != EAGAIN)
            return NET_EIO;
        if (plat_ms() - start > timeout_ms)
            return NET_ETIMEOUT;
        plat_yield();
    }
}

static int open_conn(const char *host, int port)
{
    struct sockaddr_in sa;
    memset(&sa, 0, sizeof(sa));
    sa.sin_family = AF_INET;
    sa.sin_port = htons((unsigned short)port);
    if (inet_pton(AF_INET, host, &sa.sin_addr) != 1) {
        // a name rather than an address
        struct addrinfo hint, *res = NULL;
        memset(&hint, 0, sizeof(hint));
        hint.ai_family = AF_INET;
        hint.ai_socktype = SOCK_STREAM;
        if (getaddrinfo(host, NULL, &hint, &res) != 0 || !res)
            return NET_EADDR;
        sa.sin_addr = ((struct sockaddr_in *)res->ai_addr)->sin_addr;
        freeaddrinfo(res);
    }
    int fd = socket(AF_INET, SOCK_STREAM, 0);
    if (fd < 0)
        return NET_EIO;
    set_blocking(fd, 0);
    if (connect(fd, (struct sockaddr *)&sa, sizeof(sa)) != 0) {
        if (wait_ready(fd, 1, CONNECT_MS) != 0) {
            close(fd);
            return NET_ECONNECT;
        }
        int soerr = 0;
        socklen_t sl = sizeof(soerr);
        if (getsockopt(fd, SOL_SOCKET, SO_ERROR, &soerr, &sl) != 0 || soerr != 0) {
            close(fd);
            return NET_ECONNECT;
        }
    }
    set_blocking(fd, 1);   // for sending the request
    return fd;
}

// Blocking writes, a chunk at a time so progress can be shown between them.
static int send_all(int fd, const char *p, size_t n, size_t *sent, size_t total, NetProgress cb, void *ctx)
{
    while (n) {
        ssize_t k = send(fd, p, n > CHUNK ? CHUNK : n, 0);
        if (k < 0) {
            if (errno == EINTR)
                continue;
            return NET_EIO;
        }
        p += k;
        n -= (size_t)k;
        *sent += (size_t)k;
        if (cb)
            cb(ctx, *sent, total, 1);
    }
    return 0;
}

int http_post(const char *host, int port, const char *path, const char *token,
              const void *body, size_t len, char **resp, size_t *resp_len,
              NetProgress progress, void *ctx)
{
    *resp = NULL;
    *resp_len = 0;
    int fd = open_conn(host, port);
    if (fd < 0)
        return fd;

    char head[768];
    int hn = snprintf(head, sizeof(head),
                      "POST %s HTTP/1.0\r\nHost: %s:%d\r\nUser-Agent: TamaPokeLink-DSi/1\r\n"
                      "X-TamaPoke-Token: %s\r\nContent-Type: application/octet-stream\r\n"
                      "Content-Length: %u\r\nConnection: close\r\n\r\n",
                      path, host, port, token, (unsigned)len);
    if (hn < 0 || hn >= (int)sizeof(head)) {
        close(fd);
        return NET_EPROTO;
    }
    size_t sent = 0, total = (size_t)hn + len;
    int r = send_all(fd, head, (size_t)hn, &sent, total, progress, ctx);
    if (!r && len)
        r = send_all(fd, body, len, &sent, total, progress, ctx);
    if (r) {
        close(fd);
        return r == NET_ETIMEOUT ? r : NET_EIO;
    }

    size_t cap = 8192, n = 0;
    char *buf = malloc(cap + 1);
    if (!buf) {
        close(fd);
        return NET_ENOMEM;
    }
    long content_len = -1;
    size_t body_at = 0;
    uint32_t last_data = plat_ms();
    set_blocking(fd, 0);   // the answer: polled
    for (;;) {
        if (content_len >= 0 && n >= body_at + (size_t)content_len)
            break;
        if (cap - n < CHUNK) {
            size_t ncap = cap * 2;
            char *nb = realloc(buf, ncap + 1);
            if (!nb) {
                free(buf);
                close(fd);
                return NET_ENOMEM;
            }
            buf = nb;
            cap = ncap;
        }
        errno = 0;
        ssize_t k = recv(fd, buf + n, CHUNK, 0);
        if (k == 0)
            break;   // the Mac closed: that's the end
        if (k < 0) {
            if (!would_block()) {
                free(buf);
                close(fd);
                return NET_EIO;
            }
            if (plat_ms() - last_data > IDLE_MS) {
                free(buf);
                close(fd);
                return NET_ETIMEOUT;
            }
            plat_yield();
            continue;
        }
        last_data = plat_ms();
        n += (size_t)k;
        buf[n] = '\0';
        if (!body_at) {
            char *end = strstr(buf, "\r\n\r\n");
            if (end) {
                body_at = (size_t)(end - buf) + 4;
                for (char *h = buf; h < end; h++) {
                    if ((h == buf || h[-1] == '\n') && strncasecmp(h, "Content-Length:", 15) == 0)
                        content_len = strtol(h + 15, NULL, 10);
                }
            }
        }
        if (progress && body_at && content_len > 0)
            progress(ctx, n - body_at, (size_t)content_len, 0);
    }
    close(fd);
    buf[n] = '\0';

    int status = 0;
    if (!body_at || sscanf(buf, "HTTP/%*d.%*d %d", &status) != 1) {
        free(buf);
        return NET_EPROTO;
    }
    size_t blen = n - body_at;
    if (content_len >= 0 && blen > (size_t)content_len)
        blen = (size_t)content_len;
    memmove(buf, buf + body_at, blen);
    buf[blen] = '\0';
    *resp = buf;
    *resp_len = blen;
    return status;
}

int net_discover(int port, char *ip, size_t ipsz, int *found_port)
{
    int fd = socket(AF_INET, SOCK_DGRAM, 0);
    if (fd < 0)
        return NET_EIO;
    int on = 1;
    setsockopt(fd, SOL_SOCKET, SO_BROADCAST, &on, sizeof(on));
    set_blocking(fd, 0);
    struct sockaddr_in to;
    memset(&to, 0, sizeof(to));
    to.sin_family = AF_INET;
    to.sin_port = htons((unsigned short)port);
    to.sin_addr.s_addr = htonl(INADDR_BROADCAST);
    const char ask[] = "TAMAPOKE-LINK?";
    int result = NET_ETIMEOUT;
    for (int attempt = 0; attempt < 3 && result == NET_ETIMEOUT; attempt++) {
        sendto(fd, ask, sizeof(ask) - 1, 0, (struct sockaddr *)&to, sizeof(to));
        uint32_t start = plat_ms();
        while (plat_ms() - start < 1200) {
            char msg[64];
            struct sockaddr_in from;
            socklen_t fl = sizeof(from);
            ssize_t k = recvfrom(fd, msg, sizeof(msg) - 1, 0, (struct sockaddr *)&from, &fl);
            if (k > 0) {
                msg[k] = '\0';
                if (strncmp(msg, "TAMAPOKE-LINK\t", 14) == 0) {
                    inet_ntop(AF_INET, &from.sin_addr, ip, (socklen_t)ipsz);
                    *found_port = atoi(msg + 14);
                    result = 0;
                    break;
                }
            }
            plat_yield();
        }
    }
    close(fd);
    return result;
}

const char *net_error(int code)
{
    switch (code) {
    case NET_EADDR: return "That isn't an address the DSi can reach.";
    case NET_ECONNECT: return "Nothing answered. Is TamaPoke Link running on the Mac?";
    case NET_ETIMEOUT: return "The Mac stopped answering (timed out).";
    case NET_EIO: return "The connection broke.";
    case NET_ENOMEM: return "Out of memory.";
    case NET_EPROTO: return "The answer wasn't from TamaPoke Link.";
    default: return "Network error.";
    }
}

void url_encode(char *dst, size_t n, const char *src)
{
    static const char hex[] = "0123456789ABCDEF";
    size_t o = 0;
    for (; *src && o + 4 < n; src++) {
        unsigned char c = (unsigned char)*src;
        if ((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || strchr("-_.~", c)) {
            dst[o++] = (char)c;
        } else {
            dst[o++] = '%';
            dst[o++] = hex[c >> 4];
            dst[o++] = hex[c & 15];
        }
    }
    dst[o] = '\0';
}
