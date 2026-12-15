#!/usr/bin/env python3
"""Download the sprites the Apple Watch app ships inside its bundle.

The watch app downloads every other species from PMD SpriteCollab on demand;
these few are bundled so a first run works offline (the starter choice and the
classic first eggs). Same files and layout the app caches:

  watch/Resources/Sprites/NNNN/AnimData.xml + <Anim>-Anim.png   (normal)
  watch/Resources/Sprites/NNNNs/...                              (shiny)

  python3 tools/fetch_watch_sprites.py            # the default set below
  python3 tools/fetch_watch_sprites.py 152 155    # specific dex numbers
"""
import os
import sys
import urllib.error
import urllib.request
import xml.etree.ElementTree as ET

OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'watch', 'Resources', 'Sprites')
BASE = 'https://raw.githubusercontent.com/PMDCollab/SpriteCollab/master/sprite'
# the animations the app uses (watch/App/Sprites/PMDSprite.swift, PetAction)
ANIMS = ['Idle', 'Walk', 'Sleep', 'Eat', 'Hurt', 'Hop', 'Attack']
# starter choice (1, 4, 7) + classic first eggs (25, 133) + Pichu (Pikachu's egg form)
DEFAULT = [1, 4, 7, 25, 133, 172]


def get(url):
    req = urllib.request.Request(url, headers={'User-Agent': 'tamapoke-watch-sprites'})
    try:
        return urllib.request.urlopen(req, timeout=30).read()
    except urllib.error.HTTPError as e:
        if e.code == 404:
            return None
        raise


def sheets_needed(xml):
    root = ET.fromstring(xml)
    real, copies = set(), {}
    for a in root.find('Anims'):
        name = a.find('Name').text
        if a.find('FrameWidth') is not None:
            real.add(name)
        elif a.find('CopyOf') is not None:
            copies[name] = a.find('CopyOf').text
    out = set()
    for n in ANIMS:
        n = copies.get(n, n)
        if n in real:
            out.add(n)
    return out


def fetch(dex, shiny):
    remote = f'{BASE}/{dex:04d}' + ('/0000/0001' if shiny else '')
    xml = get(f'{remote}/AnimData.xml')
    if xml is None:
        print(f'  #{dex} {"shiny " if shiny else ""}not on SpriteCollab')
        return
    folder = os.path.join(OUT, f'{dex:04d}' + ('s' if shiny else ''))
    os.makedirs(folder, exist_ok=True)
    total = len(xml)
    for sheet in sorted(sheets_needed(xml)):
        png = get(f'{remote}/{sheet}-Anim.png')
        if png:
            with open(os.path.join(folder, f'{sheet}-Anim.png'), 'wb') as f:
                f.write(png)
            total += len(png)
    with open(os.path.join(folder, 'AnimData.xml'), 'wb') as f:
        f.write(xml)
    print(f'  #{dex}{" shiny" if shiny else ""}: {total // 1024} KB')


def main():
    nums = [int(a) for a in sys.argv[1:] if a.isdigit()] or DEFAULT
    for n in nums:
        fetch(n, False)
        fetch(n, True)
    print(f'saved in {os.path.normpath(OUT)}')


if __name__ == '__main__':
    main()
