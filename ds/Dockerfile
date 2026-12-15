# The BlocksDS toolchain, with libnds, DSWiFi and the ARM7 Wi-Fi core rebuilt
# from newer upstream commits than the image ships. The image's DSWiFi
# (December 7, 2026) crashed the DSi inside lwIP as soon as the app sent data;
# the commits below fix thread-safety and CPU-to-CPU packet handoff in DSi mode
# ("lwip: Improve multithreading support", "lwip: Disable interrupts properly
# when manipulating mailboxes", "ipc: Add compiler memory barriers").
# Built by ds/build.sh. Move the pins forward (or drop this file) once a
# BlocksDS release includes them.
FROM skylyrac/blocksds:slim-latest

ARG LIBNDS=22f070cf38c7d24602d9e98c43207b66a171e4a4
ARG DSWIFI=8467cfe74ca95503faf961813186a592987706cd
ARG SDK=46a1a5377840394100d59af6d609fe8ae10bde4c

RUN set -e; cd /tmp; \
    fetch() { git clone -q "https://github.com/blocksds/$1.git" "$1" && git -C "$1" checkout -q "$2" \
              && git -C "$1" submodule -q update --init --recursive; }; \
    fetch libnds "$LIBNDS"; fetch dswifi "$DSWIFI"; fetch sdk "$SDK"; \
    make -C libnds -j"$(nproc)" install INSTALLDIR="$BLOCKSDS/libs/libnds" > /tmp/libnds.log; \
    make -C dswifi -j"$(nproc)" install INSTALLDIR="$BLOCKSDS/libs/dswifi" > /tmp/dswifi.log; \
    make -C sdk/sys/arm7/main_core -j"$(nproc)" dswifi > /tmp/arm7.log; \
    cp sdk/sys/arm7/main_core/arm7_dswifi*.elf "$BLOCKSDS/sys/arm7/main_core/"; \
    rm -rf /tmp/libnds /tmp/dswifi /tmp/sdk /tmp/*.log
