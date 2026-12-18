#!/usr/bin/env python3
"""Build the data pack for TamaPoke Link on an ESP32-S3 (esp32/), once, on the Mac.

The device never reads the ROM or the internet: everything it serves that the
Mac's link/server.py works out from them is made here, by the same Python code,
and copied to the device's flash.

  python3 tools/esp32_pack.py                  # build esp32/pack/ from this Mac's link data
  python3 tools/esp32_pack.py --no-art         # without fetching portraits and sprites
  python3 tools/esp32_pack.py --out DIR

What goes in (esp32/pack/):
  tables.bin        the game tables (from the ROM cache) and the watch's dex, for the core
  dex-list.txt      /api/ds/dex: every entry, as the Mac answers it
  dex-entries.pak   /api/ds/dex?k=: each entry's answer
  watch-dex.json    /api/watch/dex: the watch's Pokédex
  maps.pak          /api/ds/map: Unova and Johto, drawn
  portraits.pak     /api/ds/portrait: SpriteCollab portraits, normal and shiny
  sprites.pak       /api/ds/sprite: SpriteCollab idle animations, normal and shiny
  boot.pcm          the game's PC-on sound, played at boot (only when the ROM is at hand)
  manifest.json     versions, sizes and SHA-256 of each file (the device checks them)

Art that SpriteCollab doesn't have is kept as "none" (the DSi then stops asking);
art that couldn't be fetched (offline) is left out, and the device answers "try
again later" for it. Run this again to fill it in: what was fetched is cached.
"""
import argparse
import datetime
import hashlib
import json
import multiprocessing
import os
import struct
import subprocess
import sys
import tempfile
import zlib

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(HERE)
sys.path.insert(0, os.path.join(REPO, 'link'))
ESP32 = os.path.join(REPO, 'esp32')
SPECIES = 1025


def server():
    import server as s   # link/server.py (reads the watch's dex header)
    return s


def write_pak(path, items):
    """items: [(key, bytes)] -> a TPAK archive (see esp32/core/src/pak.rs). b'' means "there is none"."""
    head, blobs, off = [], [], 0
    index_len = 12 + sum(1 + len(k.encode()) + 13 for k, _ in items)
    for key, data in items:
        packed = zlib.compress(data, 9) if data else b''
        method, stored = (1, packed) if data and len(packed) < len(data) else (0, data)
        k = key.encode()
        head.append(bytes([len(k)]) + k + struct.pack('<BIII', method, index_len + off, len(stored), len(data)))
        blobs.append(stored)
        off += len(stored)
    with open(path + '.tmp', 'wb') as f:
        f.write(b'TPAK' + struct.pack('<II', 1, len(items)) + b''.join(head) + b''.join(blobs))
    os.replace(path + '.tmp', path)


def national_json(s):
    """The watch's dex as load_national() reads it, for the core's tables."""
    return {'national': [[n, s.NATIONAL[n], s.HAS_SPRITE[n], s.EVOLVES[n]] for n in sorted(s.NATIONAL)],
            'branches': [[a, b] for a, b in s.BRANCHES.items()]}


def host_tool():
    subprocess.run(['cargo', 'build', '--release', '-q', '-p', 'tamapoke-link-host'], cwd=ESP32, check=True)
    return os.path.join(ESP32, 'target', 'release', 'tamapoke-link-host')


def text_answer(lines):
    return ('\n'.join(lines) + '\n').encode('ascii', 'replace')


def build(out, romdata, portraits=None, sprites=None, log=print, boot_sound=None):
    """Write the pack to `out` from link/server.py's functions. portraits and
    sprites: {key: bytes} ("0025", "0025s"); missing keys are left out."""
    s = server()
    os.makedirs(out, exist_ok=True)
    with tempfile.TemporaryDirectory() as tmp:
        rom_json, nat_json = os.path.join(tmp, 'romdata.json'), os.path.join(tmp, 'national.json')
        with open(rom_json, 'w', encoding='utf-8') as f:
            json.dump(romdata, f, ensure_ascii=False)
        with open(nat_json, 'w', encoding='utf-8') as f:
            json.dump(national_json(s), f, ensure_ascii=False)
        subprocess.run([host_tool(), 'pack-tables', rom_json, nat_json, os.path.join(out, 'tables.bin')],
                       check=True, stdout=subprocess.DEVNULL)
    d = s.dex_data()
    with open(os.path.join(out, 'dex-list.txt'), 'wb') as f:
        f.write(text_answer(s.ds_dex_list()))
    write_pak(os.path.join(out, 'dex-entries.pak'), [(m['k'], text_answer(s.ds_dex_entry(m['k']))) for m in d['mons']])
    wd = s.watch_dex(None)
    with open(os.path.join(out, 'watch-dex.json'), 'wb') as f:
        f.write(json.dumps(wd, ensure_ascii=False).encode())
    log('drawing the maps...')
    write_pak(os.path.join(out, 'maps.pak'), [(r, s.ds_map(r)) for r in ('U', 'J')])
    write_pak(os.path.join(out, 'portraits.pak'), sorted((portraits or {}).items()))
    write_pak(os.path.join(out, 'sprites.pak'), sorted((sprites or {}).items()))
    names = ['tables.bin', 'dex-list.txt', 'dex-entries.pak', 'watch-dex.json', 'maps.pak', 'portraits.pak',
             'sprites.pak']
    boot_path = os.path.join(out, 'boot.pcm')
    if boot_sound is not None:
        # 16-bit mono at 22,050 Hz, little-endian: the device plays it as it boots
        with open(boot_path, 'wb') as f:
            f.write(struct.pack(f'<{len(boot_sound)}h', *boot_sound))
    if os.path.exists(boot_path):
        names.append('boot.pcm')   # kept from an earlier build made with the ROM
    files = {}
    for name in names:
        with open(os.path.join(out, name), 'rb') as f:
            b = f.read()
        files[name] = {'size': len(b), 'sha256': hashlib.sha256(b).hexdigest()}
    manifest = {'format': 1, 'built': datetime.datetime.now().isoformat(timespec='seconds'),
                'gameCode': romdata.get('gameCode', ''), 'dexVersion': wd['version'],
                'counts': {'portraits': len(portraits or {}), 'sprites': len(sprites or {}),
                           'dexEntries': len(d['mons'])},
                'files': files}
    with open(os.path.join(out, 'manifest.json'), 'w') as f:
        json.dump(manifest, f, indent=1)
    total = sum(v['size'] for v in files.values())
    log(f'pack: {out} ({total / 1e6:.2f} MB)')
    return manifest


# ---- fetching the art (the Mac caches it; empty = SpriteCollab has none) ----------

def _art_one(job):
    kind, n, shiny = job
    s = server()
    suffix = 's' if shiny else ''
    if kind == 'p':
        data = s.ds_portrait(n, shiny)
        cached = os.path.join(s.DATA_DIR, 'portraits', f'{n:04d}{suffix}-{s.PORTRAIT_SMALL}.bin')
    else:
        data = s.ds_sprite(n, shiny)
        cached = os.path.join(s.DATA_DIR, 'sprites', f'{n:04d}{suffix}-{s.SPRITE_MAX}.bin')
    # not cached: the fetch failed (try again later), so leave it out
    return kind, f'{n:04d}{suffix}', data if os.path.exists(cached) else None


def fetch_art(log=print, workers=8):
    jobs = [(k, n, sh) for k in ('p', 's') for n in range(1, SPECIES + 1) for sh in (False, True)]
    portraits, sprites, missing = {}, {}, 0
    with multiprocessing.Pool(workers) as pool:
        for i, (kind, key, data) in enumerate(pool.imap_unordered(_art_one, jobs, chunksize=8)):
            if data is None:
                missing += 1
            else:
                (portraits if kind == 'p' else sprites)[key] = data
            if (i + 1) % 400 == 0:
                log(f'art: {i + 1}/{len(jobs)}')
    if missing:
        log(f'{missing} pictures could not be fetched now; run this again later to add them')
    return portraits, sprites


# The pack partition in esp32/device/partitions.csv, and esp_littlefs's settings
PACK_OFFSET, PACK_SIZE = 0x350000, 0xCB0000
LFS_BLOCK = 4096


def littlefs_image(folder, image):
    """The pack folder as a LittleFS image the size of the device's pack
    partition (block size, name length and disk version as esp_littlefs reads)."""
    try:
        from littlefs import LittleFS
    except ImportError:
        raise SystemExit('Flashing needs littlefs-python once: python3 -m pip install --user littlefs-python')
    fs = LittleFS(block_size=LFS_BLOCK, block_count=PACK_SIZE // LFS_BLOCK, read_size=128, prog_size=128,
                  lookahead_size=128, cache_size=512, name_max=64, disk_version=0x00020000)
    used = 0
    for name in sorted(os.listdir(folder)):
        path = os.path.join(folder, name)
        if os.path.isfile(path):
            with open(path, 'rb') as src, fs.open(name, 'wb') as dst:
                data = src.read()
                dst.write(data)
                used += len(data)
    with open(image, 'wb') as f:
        f.write(fs.context.buffer)
    return used


def flash(folder, port=None):
    """Write the pack to the device's pack partition (the state and the Wi-Fi
    settings live elsewhere and stay)."""
    image = os.path.join(os.path.dirname(os.path.abspath(folder)), 'pack-littlefs.bin')
    used = littlefs_image(folder, image)
    print(f'LittleFS image: {used / 1e6:.1f} MB of files in a {PACK_SIZE / 1e6:.1f} MB partition')
    cmd = ['espflash', 'write-bin', '--chip', 'esp32s3'] + (['--port', port] if port else []) + [hex(PACK_OFFSET), image]
    print(' '.join(cmd))
    subprocess.run(cmd, check=True)
    print('Flashed. Press RST on the device: it checks the new pack at boot (a few seconds).')


def boot_sound(s, rom_path, name=None):
    """The game's PC-on sound from the ROM, as 16-bit samples; None (with a
    note) when the ROM isn't here."""
    rom_path = rom_path or s.find_rom(s.find_save())
    if not rom_path:
        print('No ROM here (plug in the DSi\'s SD card, or pass --rom): the pack keeps the boot sound it has, if any.')
        return None
    import nds_sound
    print(f'reading the sounds in {os.path.basename(rom_path)}...')
    sdat = nds_sound.load_sdat_from_rom(rom_path)
    name = name or nds_sound.find_boot_sound(sdat)
    if not name:
        print('No PC sound found by name in the ROM: pass --boot-sound (python3 tools/nds_sound.py ROM --list SE).')
        return None
    pcm = nds_sound.render(sdat, name)
    print(f'boot sound: {name}, {len(pcm) / nds_sound.RATE:.2f} s')
    return pcm


def main():
    ap = argparse.ArgumentParser(description=__doc__.split('\n\n')[0])
    ap.add_argument('--out', default=os.path.join(ESP32, 'pack'))
    ap.add_argument('--no-art', action='store_true', help="don't fetch portraits and sprites")
    ap.add_argument('--flash', action='store_true', help='write the pack to the device over USB after building it')
    ap.add_argument('--flash-only', action='store_true', help='write the pack already built, without building it again')
    ap.add_argument('--port', help='the serial port of the device (espflash finds it by itself)')
    ap.add_argument('--rom', help="the game's ROM, for the boot sound (found by itself on the DSi's SD card)")
    ap.add_argument('--boot-sound', help='which of the game\'s sounds plays at boot (default: the PC turning on)')
    args = ap.parse_args()
    if args.flash_only:
        return flash(args.out, args.port)
    s = server()
    data = s.romdata()
    if data is None or 'moveType' not in data:
        raise SystemExit("The game tables aren't on this Mac yet: run link/server.py with the DSi's SD card "
                         "(or the ROM) in once, or link/server.py --ds-setup.")
    portraits, sprites = ({}, {}) if args.no_art else fetch_art()
    build(args.out, data, portraits, sprites, boot_sound=boot_sound(s, args.rom, args.boot_sound))
    if args.flash:
        flash(args.out, args.port)


if __name__ == '__main__':
    main()
