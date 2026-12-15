#!/bin/sh
# Run TamaPoke Link for DSi on this Mac against a running link/server.py, from a
# script of button presses, and save both screens as PNGs (see host.c).
#
#   ds/test/run.sh <sd-root/> <script> <out-dir>
#
# <sd-root/> stands in for the DSi's SD card: a save under it (roms/nds/saves/…)
# and tamapoke/link.ini (host, port, token). Use copies, not your real card.
set -e
HERE="$(cd "$(dirname "$0")" && pwd)"
mkdir -p "$HERE/build" "$3"
cc -std=gnu11 -O1 -g -Wall -Wextra -Wno-unused-parameter -fsanitize=address,undefined \
   -o "$HERE/build/host" "$HERE/host.c" "$HERE"/../source/app.c "$HERE"/../source/gfx.c \
   "$HERE"/../source/link.c "$HERE"/../source/net.c "$HERE"/../source/store.c
"$HERE/build/host" "$1" "$3" "$2"
python3 "$HERE/shots.py" "$3"
