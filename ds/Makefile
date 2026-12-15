# TamaPoke Link for DSi. Build with BlocksDS (https://blocksds.skylyrac.net):
#   ds/build.sh          (in Docker, nothing to install)
#   make -C ds           (with BlocksDS installed, BLOCKSDS set)

BLOCKSDS	?= /opt/blocksds/core

NAME		:= TamaPokeLink
GAME_TITLE	:= TamaPoke Link
GAME_SUBTITLE	:= Pokemon to your Apple Watch
GAME_AUTHOR	:= TamaPoke
GAME_ICON	:= icon.bmp

SOURCEDIRS	:= source

# Wi-Fi needs an ARM7 core with DSWiFi (WPA2 in DSi mode)
ARM7ELF		:= $(BLOCKSDS)/sys/arm7/main_core/arm7_dswifi.elf
LIBS		:= -ldswifi9 -lnds9
LIBDIRS		:= $(BLOCKSDS)/libs/dswifi \
		   $(BLOCKSDS)/libs/libnds

include $(BLOCKSDS)/sys/default_makefiles/rom_arm9/Makefile
