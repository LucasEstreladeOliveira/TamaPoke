#!/usr/bin/env python3
"""Point the watch app and the DSi app at TamaPoke Link on the ESP32-S3
(replaces link/server.py --watch-config and --ds-setup).

  python3 tools/esp32_config.py --device 192.168.1.50        # ask the device itself
  python3 tools/esp32_config.py --ip 192.168.1.50 --watch-token W --ds-token D

--device reads the address and both tokens from the device's setup page, which
answers only while the device is in setup mode (its own Wi-Fi, TamaPoke-Setup)
or for 5 minutes after a short press of its BOOT button. The tokens also print
on its serial console at boot.

It writes:
  watch/Link.xcconfig        TAMAPOKE_LINK_HOST / _IP / _PORT / _TOKEN (rebuild the watch app after)
  <card>/tamapoke/link.ini   host, port, token for the DSi app (its save= line is kept)

The DSi app finds the device by itself on the Wi-Fi too (UDP broadcast), but
reserve the device's address in your router so it doesn't change.
"""
import argparse
import glob
import json
import os
import urllib.request

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(HERE)
WATCH_XCCONFIG = os.path.join(REPO, 'watch', 'Link.xcconfig')
PORT = 8642


def ds_card():
    """The SD card that holds the DSi's games, if one is plugged in."""
    for v in sorted(glob.glob('/Volumes/*')):
        if os.path.isdir(os.path.join(v, 'roms', 'nds')) or os.path.isdir(os.path.join(v, '_nds')):
            return v
    return None


def from_device(addr, port):
    url = f'http://{addr}:{port}/setup.json'
    try:
        with urllib.request.urlopen(url, timeout=8) as r:
            info = json.load(r)
    except OSError as e:
        raise SystemExit(f"The device didn't answer at {url} ({e}). Press its BOOT button once (setup "
                         f"answers for 5 minutes after), or pass --ip, --watch-token and --ds-token.")
    return info['ip'], info.get('port', port), info['watchToken'], info['dsToken']


def write_watch(host, ip, port, token):
    lines = ['// Written by tools/esp32_config.py: how the watch app reaches TamaPoke Link on the ESP32-S3.',
             '// Not committed (it holds the token). Rebuild the watch app after changing it.',
             f'TAMAPOKE_LINK_HOST = {host or ""}', f'TAMAPOKE_LINK_IP = {ip or ""}',
             f'TAMAPOKE_LINK_PORT = {port}', f'TAMAPOKE_LINK_TOKEN = {token}', '']
    with open(WATCH_XCCONFIG, 'w') as f:
        f.write('\n'.join(lines))
    os.chmod(WATCH_XCCONFIG, 0o600)
    print(f'wrote {WATCH_XCCONFIG} (host {host or "-"}, ip {ip}, port {port}); rebuild the watch app')


def write_ds(card, ip, port, token):
    folder = os.path.join(card, 'tamapoke')
    os.makedirs(folder, exist_ok=True)
    ini = os.path.join(folder, 'link.ini')
    keep = []
    if os.path.exists(ini):   # what the DSi app wrote itself (the save it uses)
        keep = [ln for ln in open(ini, encoding='ascii', errors='ignore').read().splitlines() if ln.startswith('save=')]
    with open(ini, 'w', encoding='ascii') as f:
        f.write('\n'.join(['# TamaPoke Link for DSi: how to reach the link. Written by tools/esp32_config.py.',
                           f'host={ip}', f'port={port}', f'token={token}'] + keep) + '\n')
    print(f'wrote {ini} (link at {ip}:{port})')


def main():
    ap = argparse.ArgumentParser(description=__doc__.split('\n\n')[0])
    ap.add_argument('--device', metavar='ADDR', help='ask the device (its IP, or tamapoke.local)')
    ap.add_argument('--ip')
    ap.add_argument('--host', default='tamapoke.local', help='the name the watch tries first (default tamapoke.local)')
    ap.add_argument('--port', type=int, default=PORT)
    ap.add_argument('--watch-token')
    ap.add_argument('--ds-token')
    ap.add_argument('--card', help="the DSi's SD card (found by itself if plugged in)")
    ap.add_argument('--no-watch', action='store_true')
    ap.add_argument('--no-ds', action='store_true')
    args = ap.parse_args()
    if args.device:
        ip, port, wt, dt = from_device(args.device, args.port)
    else:
        if not (args.ip and args.watch_token and args.ds_token):
            raise SystemExit('Give --device ADDR, or --ip, --watch-token and --ds-token.')
        ip, port, wt, dt = args.ip, args.port, args.watch_token, args.ds_token
    if not args.no_watch:
        write_watch(args.host, ip, port, wt)
    if not args.no_ds:
        card = args.card or ds_card()
        if card and os.path.isdir(card):
            write_ds(card, ip, port, dt)
        else:
            print("No DSi SD card found: plug it in and run this again (or pass --card), or let the DSi app "
                  "find the link on the Wi-Fi.")


if __name__ == '__main__':
    main()
