// TamaPoke Link for DSi: the DSi side (screens, buttons, Wi-Fi, SD card).
// Everything else is in app.c and runs the same on a Mac (ds/test).
#include <nds.h>
#include <dswifi9.h>
#include <fat.h>

#include <stdio.h>
#include <string.h>

#include "app.h"
#include "gfx.h"
#include "plat.h"

static volatile uint32_t vblanks;
static u16 *vram_top, *vram_bot;

static void on_vblank(void)
{
    vblanks++;
}

uint32_t plat_ms(void)
{
    return (uint32_t)((uint64_t)vblanks * 1000 / 60);
}

void plat_yield(void)
{
    cothread_yield();   // DSWiFi's network thread runs meanwhile
}

void plat_present(void)
{
    DC_FlushRange(scr_top.p, sizeof(scr_top.p));
    DC_FlushRange(scr_bot.p, sizeof(scr_bot.p));
    dmaCopy(scr_top.p, vram_top, sizeof(scr_top.p));
    dmaCopy(scr_bot.p, vram_bot, sizeof(scr_bot.p));
}

// ---- Wi-Fi: the console's own saved connections (DSi mode reads 4-6, WPA2 too) ----

static int wifi_started;
static uint32_t wifi_since;

void plat_wifi_retry(void)
{
    if (!wifi_started) {
        Wifi_InitDefault(INIT_ONLY | WIFI_ATTEMPT_DSI_MODE);
        wifi_started = 1;
    }
    if (Wifi_AssocStatus() == ASSOCSTATUS_ASSOCIATED)
        return;
    Wifi_DisconnectAP();
    Wifi_AutoConnect();
    wifi_since = plat_ms();
}

int plat_wifi(const char **detail)
{
    if (!wifi_started) {
        *detail = "Starting the Wi-Fi...";
        return WIFI_JOINING;
    }
    switch (Wifi_AssocStatus()) {
    case ASSOCSTATUS_ASSOCIATED:
        *detail = "Connected.";
        return WIFI_READY;
    case ASSOCSTATUS_CANNOTCONNECT:
        *detail = "Couldn't join any of the networks saved in System Settings > Internet.";
        return WIFI_FAILED;
    case ASSOCSTATUS_SEARCHING:
        *detail = "Looking for your network...";
        break;
    case ASSOCSTATUS_AUTHENTICATING:
        *detail = "Signing in to the network...";
        break;
    case ASSOCSTATUS_ASSOCIATING:
        *detail = "Joining the network...";
        break;
    case ASSOCSTATUS_ACQUIRINGDHCP:
        *detail = "Getting an address from the router...";
        break;
    default:
        *detail = "Starting the Wi-Fi...";
        break;
    }
    if (plat_ms() - wifi_since > 45000) {
        *detail = "Timed out joining the network. Check System Settings > Internet.";
        return WIFI_FAILED;
    }
    return WIFI_JOINING;
}

int main(int argc, char **argv)
{
    defaultExceptionHandler();

    videoSetMode(MODE_5_2D);
    videoSetModeSub(MODE_5_2D);
    vramSetBankA(VRAM_A_MAIN_BG);
    vramSetBankC(VRAM_C_SUB_BG);
    int bg_top = bgInit(3, BgType_Bmp16, BgSize_B16_256x256, 0, 0);
    int bg_bot = bgInitSub(3, BgType_Bmp16, BgSize_B16_256x256, 0, 0);
    vram_top = bgGetGfxPtr(bg_top);
    vram_bot = bgGetGfxPtr(bg_bot);
    lcdMainOnTop();

    irqSet(IRQ_VBLANK, on_vblank);
    irqEnable(IRQ_VBLANK);
    keysSetRepeat(20, 5);

    // the card the app runs from: "sd:/" on the DSi's own SD, "fat:/" on a flashcart
    const char *root = isDSiMode() ? "sd:/" : "fat:/";
    if (argc > 0 && argv[0] && strncmp(argv[0], "fat:", 4) == 0)
        root = "fat:/";
    if (!fatInitDefault()) {
        fill(&scr_top, 0, 0, SW, SH, RGB(36, 36, 44));
        text(&scr_top, 10, 20, "Can't read the SD card.", RGB(255, 255, 255), 1);
        plat_present();
        while (1)
            cothread_yield_irq(IRQ_VBLANK);
    }

    app_init(root);
    plat_wifi_retry();   // join while the save is being picked

    while (1) {
        cothread_yield_irq(IRQ_VBLANK);
        scanKeys();
        Input in;
        memset(&in, 0, sizeof(in));
        in.down = keysDown();
        in.repeat = keysDownRepeat();
        if (in.down & KEY_TOUCH) {
            touchPosition t;
            touchRead(&t);
            in.touch = 1;
            in.tx = t.px;
            in.ty = t.py;
        }
        int r = app_frame(&in);
        if (r < 0)
            break;
        if (r > 0)
            plat_present();
    }
    return 0;
}
