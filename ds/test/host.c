// Runs TamaPoke Link for DSi on a Mac, against a running link/server.py, and
// writes both screens to files as it goes (ds/test/run.sh turns them into PNGs).
//
//   host <sd-root/> <out-dir> <script>
//
// The script is one step per line:
//   press A|B|X|Y|L|R|UP|DOWN|LEFT|RIGHT|START|SELECT   one press
//   touch X Y                                          tap the bottom screen
//   wait N                                             N frames (60 a second)
//   shot NAME                                          write NAME.bin (top then bottom, 15-bit)
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/time.h>
#include <unistd.h>

#include "../source/app.h"
#include "../source/gfx.h"
#include "../source/plat.h"

uint32_t plat_ms(void)
{
    struct timeval tv;
    gettimeofday(&tv, NULL);
    return (uint32_t)(tv.tv_sec * 1000 + tv.tv_usec / 1000);
}

void plat_yield(void)
{
    usleep(500);
}

int plat_wifi(const char **detail)
{
    *detail = "Connected";
    return WIFI_READY;
}

void plat_wifi_retry(void) {}
void plat_present(void) {}

static const struct { const char *name; uint32_t bit; } KEYS[] = {
    { "A", K_A }, { "B", K_B }, { "X", K_X }, { "Y", K_Y }, { "L", K_L }, { "R", K_R },
    { "UP", K_UP }, { "DOWN", K_DOWN }, { "LEFT", K_LEFT }, { "RIGHT", K_RIGHT },
    { "START", K_START }, { "SELECT", K_SELECT },
};

static int step(const Input *in)
{
    int r = app_frame(in);
    usleep(2000);
    return r;
}

int main(int argc, char **argv)
{
    if (argc < 4) {
        fprintf(stderr, "usage: host <sd-root/> <out-dir> <script>\n");
        return 2;
    }
    app_init(argv[1]);
    FILE *f = fopen(argv[3], "r");
    if (!f)
        return 2;
    char line[128];
    Input idle = { 0 };
    step(&idle);
    while (fgets(line, sizeof(line), f)) {
        char cmd[16], arg[64];
        int a = 0, b = 0;
        if (sscanf(line, "%15s", cmd) != 1 || cmd[0] == '#')
            continue;
        Input in = { 0 };
        if (strcmp(cmd, "press") == 0 && sscanf(line, "%*s %63s", arg) == 1) {
            for (size_t i = 0; i < sizeof(KEYS) / sizeof(KEYS[0]); i++)
                if (strcmp(arg, KEYS[i].name) == 0)
                    in.down = in.repeat = KEYS[i].bit;
            if (step(&in) < 0)
                break;
        } else if (strcmp(cmd, "touch") == 0 && sscanf(line, "%*s %d %d", &a, &b) == 2) {
            in.touch = 1;
            in.tx = a;
            in.ty = b;
            if (step(&in) < 0)
                break;
        } else if (strcmp(cmd, "wait") == 0 && sscanf(line, "%*s %d", &a) == 1) {
            for (int i = 0; i < a; i++)
                if (step(&idle) < 0)
                    break;
        } else if (strcmp(cmd, "shot") == 0 && sscanf(line, "%*s %63s", arg) == 1) {
            char path[512];
            snprintf(path, sizeof(path), "%s/%s.bin", argv[2], arg);
            FILE *o = fopen(path, "wb");
            if (o) {
                fwrite(scr_top.p, sizeof(px), SW * SH, o);
                fwrite(scr_bot.p, sizeof(px), SW * SH, o);
                fclose(o);
            }
            printf("shot %s\n", arg);
        }
    }
    fclose(f);
    return 0;
}
