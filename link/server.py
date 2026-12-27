#!/usr/bin/env python3
"""TamaPoke Link: move Pokémon between a Pokémon Boundless Black 2 save and
the TamaPoke Apple Watch app.

  python3 link/server.py                 # start, and open the page in the browser
  python3 link/server.py --watch-config  # write watch/Link.xcconfig (then rebuild the watch app)
  python3 link/server.py --ds-setup      # put the DSi app and its settings on the DSi's SD card

The page (http://localhost:8642) shows the save's party and boxes and what's on
the watch. Sending a Pokémon to the watch takes it out of the save right away
(after a backup) and holds it here until the watch syncs over Wi-Fi; Pokémon
the watch sends back wait here until you put them in a box.

Only standard-library Python. Data lives in ~/Library/Application Support/TamaPoke Link:
state.json, the watch's token, backups/ of every save written, and the game
tables read from your ROM (cache/). TAMAPOKE_LINK_DATA=<dir> puts them elsewhere.
"""
import argparse
import base64
import datetime
import glob
import hashlib
import json
import os
import random
import re
import secrets
import shutil
import socket
import subprocess
import sys
import threading
import time
import unicodedata
import urllib.error
import urllib.parse
import urllib.request
import uuid
import webbrowser
import zlib
import xml.etree.ElementTree as ET
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import gen5  # noqa: E402
import dex  # noqa: E402
import dexmap  # noqa: E402
import png  # noqa: E402
import rom  # noqa: E402
import savefile  # noqa: E402

REPO = os.path.dirname(HERE)
DEX_HEADER = os.path.join(REPO, 'watch', 'Engine', 'dex_national.h')
WATCH_XCCONFIG = os.path.join(REPO, 'watch', 'Link.xcconfig')
DATA_DIR = os.environ.get('TAMAPOKE_LINK_DATA') or os.path.expanduser('~/Library/Application Support/TamaPoke Link')
DS_SNAPSHOT = os.path.join(DATA_DIR, 'ds-save.sav')   # the last save the DSi sent
PORT = 8642
MET_LINK_TRADE = 30001
MAX_BACKUPS = 60
WATCH_TEAM_MAX = 6


# ---- the watch app's dex (names, sprites, evolutions) ----------------------

def load_national():
    src = open(DEX_HEADER, encoding='utf-8').read()
    names, sprite, evolves = {}, {}, {}
    pat = re.compile(r'\{ "((?:[^"\\]|\\.)*)", (\d+), \d+, \w+, 0x[0-9A-Fa-f]+, (?:\d+, ){6}(\d+) \},\s*// (\d+) ')
    for m in pat.finditer(src):
        n = int(m.group(4))
        names[n] = m.group(1).replace('\\"', '"')
        evolves[n] = int(m.group(2))
        sprite[n] = int(m.group(3)) & 1
    branches = {}
    block = src[src.index('DEX_BRANCHES[]'):]
    block = block[:block.index('};')]
    for a, b in re.findall(r'\{\s*(\d+),\s*(\d+)\s*\}', block):
        branches.setdefault(int(a), []).append(int(b))
    if len(names) != 1025:
        raise SystemExit(f'could not read {DEX_HEADER}')
    return names, sprite, evolves, branches


NATIONAL, HAS_SPRITE, EVOLVES, BRANCHES = load_national()


def later_forms(nat):
    """Every species this one can still evolve into on the watch."""
    out, todo = [], [nat]
    while todo:
        n = todo.pop()
        for nxt in BRANCHES.get(n) or ([EVOLVES[n]] if EVOLVES.get(n) else []):
            if nxt not in out:
                out.append(nxt)
                todo.append(nxt)
    return out


# ---- persistent state ------------------------------------------------------

class State:
    def __init__(self):
        os.makedirs(DATA_DIR, exist_ok=True)
        self.path = os.path.join(DATA_DIR, 'state.json')
        self.lock = threading.RLock()
        self.d = {'savePath': None, 'romPath': None, 'outbox': [], 'inbox': [], 'watch': None,
                  'recalls': [], 'deposited': [], 'log': []}
        if os.path.exists(self.path):
            with open(self.path, encoding='utf-8') as f:
                self.d.update(json.load(f))
        tok = os.path.join(DATA_DIR, 'watch-token')
        if not os.path.exists(tok):
            with open(tok, 'w') as f:
                f.write(secrets.token_urlsafe(18))
            os.chmod(tok, 0o600)
        self.token = open(tok).read().strip()

    def save(self):
        tmp = self.path + '.tmp'
        with open(tmp, 'w', encoding='utf-8') as f:
            json.dump(self.d, f, ensure_ascii=False, indent=1)
        os.replace(tmp, self.path)

    def note(self, text):
        self.d['log'] = ([{'at': time.time(), 'text': text}] + self.d['log'])[:40]


STATE = State()
ROMDATA = None
ROMDATA_FOR = None
ROMDATA_CHECKED = 0.0


# ---- finding the files -----------------------------------------------------

def find_save():
    p = STATE.d.get('savePath')
    if p and os.path.exists(p):
        return p
    hits = glob.glob('/Volumes/*/roms/nds/saves/*.sav') + glob.glob('/Volumes/*/*/saves/*.sav')
    hits = [h for h in hits if 'boundless' in os.path.basename(h).lower()]
    return sorted(hits)[0] if hits else None


def find_rom(save_path):
    p = STATE.d.get('romPath')
    if p and os.path.exists(p):
        return p
    if save_path:
        stem = os.path.splitext(os.path.basename(save_path))[0]
        d = os.path.dirname(os.path.dirname(save_path))
        for cand in (os.path.join(d, stem + '.nds'), os.path.join(os.path.dirname(save_path), stem + '.nds')):
            if os.path.exists(cand):
                return cand
    hits = [h for h in glob.glob('/Volumes/*/roms/nds/*.nds') if 'boundless' in os.path.basename(h).lower()]
    return sorted(hits)[0] if hits else None


def romdata(save_path=None):
    """The game tables: from the ROM (cached), or the last cache if the ROM isn't here."""
    global ROMDATA, ROMDATA_FOR
    path = find_rom(save_path or find_save())
    if path and path != ROMDATA_FOR:
        ROMDATA = rom.load(path, NATIONAL, os.path.join(DATA_DIR, 'cache'))
        ROMDATA_FOR = path
    global ROMDATA_CHECKED
    if ROMDATA is None or ('moveType' not in ROMDATA and time.time() - ROMDATA_CHECKED > 10):
        # no ROM here: the newest cache (which --ds-setup refreshes from the card's ROM)
        ROMDATA_CHECKED = time.time()
        ROMDATA = rom.load_cached(os.path.join(DATA_DIR, 'cache')) or ROMDATA
    return ROMDATA


class Tables:
    def __init__(self, data):
        self.d = data
        self.to_nat = {int(k): v for k, v in data['toNational'].items()}
        self.from_nat = {v: k for k, v in self.to_nat.items()}

    def move_info(self, move, pp, ups):
        """A known move: name, type (-1 until the ROM is read again), PP left and the most it can have."""
        types, base = self.d.get('moveType') or [], self.d['movePP']
        top = base[move] if move < len(base) else 0
        return {'name': self.name('moves', move), 'type': types[move] if move < len(types) else -1,
                'pp': pp, 'maxPP': top * (5 + ups) // 5}

    def personal(self, species, form=0):
        per = self.d['personal'][species]
        if form and per and per['forms'] > 1 and per['formIndex']:
            alt = self.d['personal'][per['formIndex'] + form - 1]
            if alt:
                return alt
        return per

    def name(self, list_name, i):
        lst = self.d[list_name]
        return lst[i] if 0 <= i < len(lst) else f'#{i}'


# ---- describing a Pokémon --------------------------------------------------

def describe(plain, t, where=None):
    p = gen5.parse(plain)
    per = t.personal(p['species'], p['form'])
    nat = t.to_nat.get(p['species'], 0)
    level = gen5.level_for_exp(per['growth'], p['exp'])
    effect = gen5.nature_effect(p['nature'])
    out = {
        'where': where,
        'species': nat,
        'speciesName': NATIONAL.get(nat, t.name('species', p['species'])),
        # the game abbreviates long names ("Corvknight"): show the real one unless nicknamed
        'nickname': p['nickname'] if p['nicknamed'] else NATIONAL.get(nat, p['nickname']),
        'nicknamed': p['nicknamed'],
        'level': level,
        'exp': p['exp'],
        'shiny': p['shiny'],
        'gender': '' if p['genderless'] else ('F' if p['female'] else 'M'),
        'form': p['form'],
        'egg': p['egg'],
        'nature': t.name('natures', p['nature']),
        'natureUp': effect[0] if effect else -1,
        'natureDown': effect[1] if effect else -1,
        'ability': t.name('abilities', p['ability'] + (256 if p['ability'] < 256 and per and
                                                     p['ability'] + 256 in per['abilities'] and
                                                     p['ability'] not in per['abilities'] else 0)),
        'item': t.name('items', p['item']) if p['item'] else '',
        'moves': [t.name('moves', m) for m in p['moves'] if m],
        'moveInfo': [t.move_info(m, p['pp'][i], p['ppUps'][i]) for i, m in enumerate(p['moves']) if m],
        'ivs': p['ivs'],
        'evs': p['evs'],
        'base': per['base'],
        'stats': gen5.calc_stats(per['base'], p['ivs'], p['evs'], level, p['nature']),
        'growth': per['growth'],
        'ot': p['ot'],
        'friendship': p['friendship'],
    }
    reason = ''
    if p['egg']:
        reason = 'Eggs stay in the game.'
    elif not nat:
        reason = 'Unknown species.'
    elif not HAS_SPRITE.get(nat):
        reason = 'No watch sprite exists for this species yet.'
    out['canSend'] = not reason
    out['reason'] = reason
    return out


def visitor_payload(plain, t, vid):
    """What the watch stores for a Pokémon from the save (raw bytes come back untouched)."""
    v = describe(plain, t)
    v.pop('where')
    v['id'] = vid
    v['raw'] = base64.b64encode(plain).decode()
    v['evoBase'] = {str(n): t.personal(t.from_nat[n])['base'] for n in later_forms(v['species']) if n in t.from_nat}
    return v


# ---- the save --------------------------------------------------------------

def open_save():
    path = find_save()
    if not path:
        raise savefile.SaveError('Insert the DSi\'s SD card (or choose the save file).')
    return savefile.Save(path)


def write_save(sv):
    backups = os.path.join(DATA_DIR, 'backups')
    backup = sv.write(backups)
    files = sorted(glob.glob(os.path.join(backups, '*.sav')), key=os.path.getmtime)
    for old in files[:-MAX_BACKUPS]:
        os.remove(old)
    return backup


def save_view(sv=None):
    if sv is None:
        try:
            sv = open_save()
        except (savefile.SaveError, OSError) as e:
            return {'error': str(e)}
    data = romdata(sv.path)
    if data is None:
        return {'error': 'The ROM is needed once to read the game\'s tables: put "Boundless Black 2 .nds" next to the save (roms/nds) or choose it.'}
    t = Tables(data)
    party = []
    for i in range(sv.party_count()):
        plain = sv.get(('party', i))
        party.append(describe(plain, t, ['party', i]) if plain else None)
    if sum(1 for p in party if p and not p['egg']) <= 1:
        for p in party:
            if p and p['canSend']:
                p['canSend'], p['reason'] = False, 'Your party needs at least one Pokémon.'
    boxes = []
    for b in range(savefile.BOXES):
        row = []
        for s in range(savefile.BOX_SLOTS):
            plain = sv.get(('box', b, s))
            row.append(describe(plain, t, ['box', b, s]) if plain else None)
        boxes.append(row)
    return {'path': sv.path, 'trainer': sv.trainer(), 'party': party, 'boxes': boxes, 'boxNames': sv.box_names()}


def page_view():
    """The save for the page: the card's when it's here, else the last one the DSi sent (to look at only)."""
    v = save_view()
    if not v.get('error'):
        return v
    try:
        at = os.path.getmtime(DS_SNAPSHOT)
        with open(DS_SNAPSHOT, 'rb') as f:
            last = save_view(savefile.Save(data=f.read()))
    except (savefile.SaveError, OSError):
        return v
    if last.get('error'):
        return v
    for p in last['party'] + [p for row in last['boxes'] for p in row]:
        if p:
            p['canSend'], p['reason'] = False, 'This is the last save the DSi sent. Use TamaPoke Link on the DSi to move it.'
    last['path'] = (STATE.d.get('ds') or {}).get('save') or os.path.basename(DS_SNAPSHOT)
    last['snapshotAt'] = at
    return last


def tables(sv):
    data = romdata(sv.path)
    if data is None:
        raise savefile.SaveError('The ROM is needed once to read the game\'s tables: open the page on the Mac '
                                 'with the SD card in it first.')
    return Tables(data)


def take(sv, where):
    """Take a Pokémon out of a save (in memory) for the watch -> (plain bytes, tables)."""
    if not (isinstance(where, list) and where and where[0] in ('party', 'box')):
        raise ApiError('which Pokémon?')
    t = tables(sv)
    where = [where[0]] + [int(x) for x in where[1:]]
    plain = sv.get(tuple(where) if where[0] == 'party' else ('box', where[1], where[2]))
    if plain is None:
        raise savefile.SaveError('That slot is empty now (was the save changed in the game?).')
    info = describe(plain, t)
    if not info['canSend']:
        raise savefile.SaveError(info['reason'])
    if where[0] == 'party':
        sv.take_party(where[1])
    else:
        sv.take_box(where[1], where[2])
    return plain, t


def put(sv, plain, prefer_box=None):
    """Put a Pokémon in the first free box slot of a save (in memory) -> (box, slot)."""
    spot = sv.first_empty(prefer_box)
    if spot is None:
        raise savefile.SaveError('Every box is full.')
    sv.put_box(plain, *spot)
    return spot


def deposit(sv, ids, prefer_box=None):
    """Put Pokémon from the watch into a save (in memory) -> [(inbox item, (box, slot))]."""
    t = tables(sv)
    trainer = sv.trainer()
    done = []
    for item in [i for i in STATE.d['inbox'] if i['id'] in ids]:
        plain = from_watch(item['pkg'], t, trainer)
        spot = sv.first_empty(prefer_box)
        if spot is None:
            break
        sv.put_box(plain, *spot)
        done.append((item, spot))
    if not done:
        raise ApiError('nothing to put away (or the boxes are full)')
    return done


def deposited(done, where=''):
    """Bookkeeping once Pokémon from the watch are written to a save."""
    for item, (b, s) in done:
        STATE.d['inbox'] = [i for i in STATE.d['inbox'] if i['id'] != item['id']]
        STATE.d['deposited'] = (taken_ids(item) + STATE.d['deposited'])[:300]
        STATE.note(f'{item["preview"]["nick"] or item["preview"]["speciesName"]} is in box {b + 1}{where}')


def taken_ids(item):
    """What marks an inbox item as handled: its id, and the watch pet's own id
    (uid), so the same pet sent again from the other device isn't taken twice."""
    uid = item['pkg'].get('uid')
    return [item['id']] + ([f'uid:{uid}'] if uid else [])


# ---- Pokémon coming back from the watch ------------------------------------

def _pick_ability(per, slot):
    """The ability for a slot (0, 1, 2 = hidden), avoiding ones the hack numbers
    above 255 when the record can't hold them (it keeps one byte)."""
    abil = per['abilities']
    order = [slot] + [k for k in (0, 1) if k != slot]
    for k in order:
        a = abil[k]
        if a and a < 256:
            return a, k == 2
    return abil[slot] & 0xFF, slot == 2


def from_watch(pkg, t, trainer):
    """A Pokémon the watch sent -> plain PK5 bytes for the save."""
    nat = int(pkg['species'])
    if nat not in t.from_nat:
        raise savefile.SaveError(f'The game has no species #{nat}.')
    internal = t.from_nat[nat]
    level = max(1, min(100, int(pkg.get('level', 5))))
    nick = (pkg.get('nick') or '').strip()
    rom_name = t.name('species', internal)

    if pkg.get('raw'):  # it came from this save: give it back with its progress
        plain = base64.b64decode(pkg['raw'])
        p = gen5.parse(plain)
        old_per = t.personal(p['species'], p['form'])
        old_level = gen5.level_for_exp(old_per['growth'], p['exp'])
        if p['species'] != internal:
            plain = gen5.set_species(plain, internal, rom_name, form=0)
            per = t.personal(internal)
            slot = 2 if p['hiddenAbility'] else (p['pid'] >> 16) & 1
            ability, _ = _pick_ability(per, slot)
            plain = gen5.set_ability(plain, ability)
        per = t.personal(internal, gen5.parse(plain)['form'])
        if level > old_level:
            plain = gen5.set_exp(plain, gen5.exp_for_level(per['growth'], level))
        elif gen5.level_for_exp(per['growth'], p['exp']) != old_level:   # growth rate changed with the species
            plain = gen5.set_exp(plain, gen5.exp_for_level(per['growth'], old_level))
        if nick and nick != gen5.parse(plain)['nickname'] and nick != NATIONAL.get(nat):
            plain = gen5.set_nickname(plain, nick)
        return plain

    # raised on the watch, or caught in a wild battle there: a new Pokémon, met
    # through a link trade, OT is you. A caught one is in the ball it was caught
    # with and has a wild one's random IVs; a raised one's come from its genes.
    caught = bool(pkg.get('caught'))
    per = t.personal(internal)
    pid = random.getrandbits(32)
    if pkg.get('shiny'):
        low = pid & 0xFFFF
        high = (trainer['tid'] ^ trainer['sid'] ^ low ^ random.randrange(8)) & 0xFFFF
        pid = (high << 16) | low
    ratio = per['gender']
    genderless = ratio == 255
    female = ratio == 254 or (0 < ratio < 254 and (pid & 0xFF) < ratio)
    genes = pkg.get('genes') or [100, 100, 100]
    iv_from_gene = [max(0, min(31, (int(g) - 90) * 31 // 20)) for g in genes]
    ivs = [random.randrange(32), iv_from_gene[0], iv_from_gene[1],
           random.randrange(32), random.randrange(32), iv_from_gene[2]]
    if caught:
        ivs = [random.randrange(32) for _ in range(6)]
    ball = max(1, min(25, int(pkg.get('ball') or 4))) if caught else 4   # 2: Ultra Ball
    ability, hidden = _pick_ability(per, (pid >> 16) & 1)
    learned = []
    for move, lv in t.d['learnsets'][internal]:
        if lv <= level and move:
            if move in learned:
                learned.remove(move)
            learned.append(move)
    moves = learned[-4:] or [33]
    today = datetime.date.today()
    plain = gen5.build(
        pid=pid, species=internal, name=nick or rom_name,
        level_exp=gen5.exp_for_level(per['growth'], level),
        tid=trainer['tid'], sid=trainer['sid'], ot=trainer['name'], ot_female=trainer['female'],
        language=trainer['language'] or 2, origin=trainer['game'] or 23,
        ivs=ivs, nature=random.randrange(25), ability=ability, hidden=hidden,
        friendship=min(255, per['friendship'] + int(pkg.get('bond', 0))),
        moves=moves, pps=[t.d['movePP'][m] if m < len(t.d['movePP']) else 10 for m in moves],
        female=female, genderless=genderless, met_level=level, met_place=MET_LINK_TRADE,
        met_date=(today.year - 2000, today.month, today.day), ball=ball)
    if nick:
        plain = gen5.set_nickname(plain, nick)
    return plain


def inbox_preview(pkg):
    nat = int(pkg.get('species', 0))
    return {'species': nat, 'speciesName': NATIONAL.get(nat, '?'), 'level': int(pkg.get('level', 1)),
            'shiny': bool(pkg.get('shiny')), 'nick': pkg.get('nick') or '', 'fromSave': bool(pkg.get('raw')),
            'caught': bool(pkg.get('caught'))}


# ---- network helpers -------------------------------------------------------

def mac_addresses():
    host = None
    try:
        host = subprocess.run(['scutil', '--get', 'LocalHostName'], capture_output=True, text=True, timeout=3).stdout.strip()
    except Exception:
        pass
    ip = None
    for iface in ('en0', 'en1'):
        try:
            ip = subprocess.run(['ipconfig', 'getifaddr', iface], capture_output=True, text=True, timeout=3).stdout.strip()
        except Exception:
            ip = None
        if ip:
            break
    return (host + '.local') if host else None, ip


def write_watch_config():
    host, ip = mac_addresses()
    lines = ['// Written by link/server.py --watch-config: how the watch app reaches TamaPoke Link.',
             '// Not committed (it holds the token). Rebuild the watch app after changing it.',
             f'TAMAPOKE_LINK_HOST = {host or ""}',
             f'TAMAPOKE_LINK_IP = {ip or ""}',
             f'TAMAPOKE_LINK_PORT = {PORT}',
             f'TAMAPOKE_LINK_TOKEN = {STATE.token}', '']
    with open(WATCH_XCCONFIG, 'w') as f:
        f.write('\n'.join(lines))
    print(f'wrote {WATCH_XCCONFIG}: host {host}, ip {ip}, port {PORT}')


# ---- HTTP ------------------------------------------------------------------

class ApiError(Exception):
    def __init__(self, msg, status=400):
        super().__init__(msg)
        self.status = status


# ---- the DSi app -------------------------------------------------------------
#
# TamaPoke Link for DSi (ds/) manages the save on the DSi's own SD card. It
# sends the whole save once (POST /api/ds/open); the Mac keeps it as a session
# and does all the Pokémon work here, so the DSi only edits bytes. A change
# goes in two steps:
#
#   prepare  the Mac changes its copy and answers with the byte ranges that
#            change (patches) and the CRC-32 of the new file. Nothing is
#            recorded yet: the op is pending, and what it moves is reserved
#            (the watch doesn't get it, the page can't touch it).
#   commit   once the DSi has written and read back the file, the Mac records
#            the move (outbox / inbox), as the page does after writing.
#
# The DSi keeps a journal on its card around the write, so an op whose commit
# was lost (Wi-Fi dropped) is settled when the app next connects: committed if
# the file on the card was written, dropped if not. Anything still pending when
# the DSi opens a save again is dropped.
#
# Answers are plain text for the DSi: the first line is "OK..." or
# "ERR\t<message>", then one record per line, fields separated by tabs, in ASCII.

DS_SESSIONS = {}   # id -> {'name', 'data' (bytes, as on the card), 'next' {op: bytes}, 'at'}
DS_MAX_SESSIONS = 3
DS_SAVE_MAX = 2 * 1024 * 1024


def ds_log(msg):
    print(time.strftime('%H:%M:%S'), 'DSi', msg, flush=True)


def ds_keep(data):
    """Keep the save the DSi last opened (with its trades), so the page and the screensaver can show
    its boxes when the DSi is off. Only to look at, so failing to write it never stops the DSi."""
    path = DS_SNAPSHOT
    try:
        with open(path + '.tmp', 'wb') as f:
            f.write(data)
        os.replace(path + '.tmp', path)
    except OSError as e:
        ds_log(f'could not keep a copy of the save: {e}')


def ds_token():
    tok = os.path.join(DATA_DIR, 'ds-token')
    if not os.path.exists(tok):
        with open(tok, 'w') as f:
            f.write(secrets.token_urlsafe(18))
        os.chmod(tok, 0o600)
    return open(tok).read().strip()


def ds_reserved():
    """Outbox / inbox ids a pending DSi op is moving."""
    out = set()
    for p in STATE.d.get('dsPending') or []:
        out.update(p['payload'].get('ids') or [])
        if p['payload'].get('outboxId'):
            out.add(p['payload']['outboxId'])
    return out


def ds_text(s):
    """ASCII for the DSi's font, on one line and without tabs."""
    s = str(s if s is not None else '')
    s = s.replace('♀', 'F').replace('♂', 'M').replace('’', "'").replace('…', '...').replace('—', '-').replace('é', 'e')
    s = s.replace('–', '-').replace('·', '-')
    s = unicodedata.normalize('NFKD', s).encode('ascii', 'ignore').decode()
    return re.sub(r'[\t\r\n]+', ' ', s)


def ds_line(*fields):
    return '\t'.join(ds_text(f) for f in fields)


def ds_patches(old, new):
    """The ranges where new differs from old -> [(offset, bytes)], close ranges merged."""
    if len(old) != len(new):
        raise ApiError('the save changed size')
    out, step, i, n = [], 512, 0, len(old)
    while i < n:
        if old[i:i + step] == new[i:i + step]:
            i += step
            continue
        j = min(n, i + step)
        a = i
        while old[a] == new[a]:
            a += 1
        b = j
        while old[b - 1] == new[b - 1]:
            b -= 1
        if out and a - (out[-1][0] + len(out[-1][1])) <= 32:
            start = out[-1][0]
            out[-1] = (start, new[start:b])
        else:
            out.append((a, new[a:b]))
        i = j
    return out


def ds_mon(p):
    g = p['gender'] or '-'
    return ds_line(p['species'], p['speciesName'], p['nickname'], p['level'], int(p['shiny']), g, int(p['egg']),
                   int(p['canSend']), p['reason'], p['nature'], p['natureUp'], p['natureDown'], p['ability'],
                   p['item'], p['ot'], p['exp'],
                   '|'.join(f'{ds_text(m["name"])}^{m["type"]}^{m["pp"]}^{m["maxPP"]}' for m in p['moveInfo']),
                   ','.join(map(str, p['base'])), ','.join(map(str, p['ivs'])),
                   ','.join(map(str, p['evs'])), ','.join(map(str, p['stats'])))


def ds_save_lines(sv):
    v = save_view(sv)
    if v.get('error'):
        raise ApiError(v['error'])
    tr = v['trainer']
    lines = [ds_line('T', tr['name'], f'{tr["tid"]:05d}')]
    for i, p in enumerate(v['party']):
        if p:
            lines.append('P\t' + ds_line(i) + '\t' + ds_mon(p))
    for b, name in enumerate(v['boxNames']):
        lines.append(ds_line('N', b, name))
        for s, p in enumerate(v['boxes'][b]):
            if p:
                lines.append('B\t' + ds_line(b, s) + '\t' + ds_mon(p))
    return lines


def ds_link_lines():
    now = time.time()
    w = STATE.d['watch']
    held = ds_reserved()
    recalled = {r['slot'] for r in STATE.d['recalls']}
    lines = [ds_line('S', int(now - w['at']) if w else -1)]
    for p in (w or {}).get('team') or []:
        lines.append(ds_line('M', p.get('slot', 0), p.get('species', 0), p.get('name') or '', p.get('speciesName') or '',
                             p.get('level', 0), int(bool(p.get('shiny'))), int(bool(p.get('isEgg'))),
                             int(bool(p.get('fromSave'))), int(p.get('slot') in recalled)))
    for o in STATE.d['outbox']:
        lines.append(ds_line('O', o['id'], o['nickname'], o['speciesName'], o['level'], int(o['shiny']),
                             int(o['id'] in held), o['species']))
    for i in STATE.d['inbox']:
        pv = i['preview']
        lines.append(ds_line('I', i['id'], pv['nick'] or pv['speciesName'], pv['speciesName'], pv['level'],
                             int(pv['shiny']), int(pv['fromSave']), int(i['id'] in held), pv['species']))
    for entry in STATE.d['log'][:12]:
        lines.append(ds_line('L', int(now - entry['at']), entry['text']))
    return lines


def ds_session(sid):
    s = DS_SESSIONS.get(sid or '')
    if not s:
        raise ApiError('SESSION: the Mac restarted, the save is sent again', 409)
    s['at'] = time.time()
    return s


def ds_commit(p):
    """Record what a pending op moved, now that the DSi has written it."""
    pl = p['payload']
    where = ' (on the DSi)'
    if p['kind'] == 'send':
        STATE.d['outbox'].append(pl['visitor'])
        STATE.note(f'{pl["visitor"]["nickname"]} left the save for the watch{where}')
    elif p['kind'] == 'cancel':
        STATE.d['outbox'] = [o for o in STATE.d['outbox'] if o['id'] != pl['outboxId']]
        STATE.note(f'{pl["name"]} went back to box {pl["spot"][0] + 1}{where}')
    elif p['kind'] == 'deposit':
        items = {i['id']: i for i in STATE.d['inbox']}
        deposited([(items[i], tuple(spot)) for i, spot in zip(pl['ids'], pl['spots']) if i in items], where)
    STATE.d['dsPending'] = [q for q in STATE.d['dsPending'] if q['op'] != p['op']]


def ds_settle(upload_hash=None, op=None, written=False):
    """Settle pending ops: commit the one the DSi wrote, drop the rest."""
    for p in list(STATE.d.get('dsPending') or []):
        if (p['op'] == op and written) or (upload_hash and p['post'] == upload_hash):
            ds_commit(p)
        elif op is None or p['op'] == op:
            STATE.d['dsPending'] = [q for q in STATE.d['dsPending'] if q['op'] != p['op']]
    STATE.save()


def ds_prepare(sess, kind, q):
    """Make a change on a copy of the session's save -> (op id, new bytes, payload)."""
    sv = savefile.Save(data=sess['data'])
    held = ds_reserved()
    if kind == 'send':
        parts = (q.get('where') or '').split(':')
        where = [parts[0]] + [int(x) for x in parts[1:] if x.lstrip('-').isdigit()]
        plain, t = take(sv, where)
        v = visitor_payload(plain, t, str(uuid.uuid4()))
        v['from'] = where
        payload = {'visitor': v}
    elif kind == 'cancel':
        o = next((o for o in STATE.d['outbox'] if o['id'] == q.get('id')), None)
        if not o:
            raise ApiError('It already went to the watch.')
        if o['id'] in held:
            raise ApiError('It is being put back already.')
        prefer = o['from'][1] if o.get('from') and o['from'][0] == 'box' else None
        spot = put(sv, base64.b64decode(o['raw']), prefer)
        payload = {'outboxId': o['id'], 'name': o['nickname'], 'spot': list(spot)}
    elif kind == 'deposit':
        ids = [i['id'] for i in STATE.d['inbox']] if q.get('all') == '1' else [q.get('id')]
        ids = set(ids) - held
        box = int(q['box']) if (q.get('box') or '').isdigit() else None
        done = deposit(sv, ids, box)
        payload = {'ids': [item['id'] for item, _ in done], 'spots': [list(spot) for _, spot in done]}
    else:
        raise ApiError('unknown change')
    new = sv.sealed()
    op = uuid.uuid4().hex[:12]
    # one change at a time per DSi: a newer prepare replaces one that was never written
    STATE.d['dsPending'] = [p for p in STATE.d.get('dsPending') or [] if p.get('session') != sess['id']]
    STATE.d['dsPending'].append({'op': op, 'kind': kind, 'session': sess['id'], 'name': sess['name'],
                                 'post': hashlib.sha256(new).hexdigest(), 'at': time.time(), 'payload': payload})
    sess['next'] = {op: new}
    STATE.save()
    return op, new


PORTRAITS = 'https://raw.githubusercontent.com/PMDCollab/SpriteCollab/master/portrait/'
PORTRAIT_LOCK = threading.Lock()


PORTRAIT_SMALL = 28   # the box grid's size; the details show the 40x40 one


def ds_portrait(nat, shiny):
    """The species' SpriteCollab portrait for the DSi (the page's and the watch's art):
    28x28 then 40x40, DS 15-bit colour. Cached; b'' when there is none."""
    folder = os.path.join(DATA_DIR, 'portraits')
    path = os.path.join(folder, f'{nat:04d}{"s" if shiny else ""}-{PORTRAIT_SMALL}.bin')
    if os.path.exists(path):
        return open(path, 'rb').read()
    with PORTRAIT_LOCK:
        data = b''
        for url in ([f'{PORTRAITS}{nat:04d}/0000/0001/Normal.png'] if shiny else []) + [f'{PORTRAITS}{nat:04d}/Normal.png']:
            try:
                with urllib.request.urlopen(url, timeout=10) as r:
                    data = r.read()
                break
            except urllib.error.HTTPError as e:
                if e.code != 404:
                    return b''   # try again next time
            except (urllib.error.URLError, OSError):
                return b''
        out = b''
        if data:
            w, h, rows = png.decode(data)
            small = png.scale(rows, w, h, PORTRAIT_SMALL, PORTRAIT_SMALL)
            out = png.to_ds(small) + png.to_ds(png.scale(rows, w, h, 40, 40))
        os.makedirs(folder, exist_ok=True)
        with open(path, 'wb') as f:
            f.write(out)   # empty: SpriteCollab has no portrait for it
        return out


SPRITES = 'https://raw.githubusercontent.com/PMDCollab/SpriteCollab/master/sprite/'
SPRITE_MAX = 32       # fits a box cell; bigger Pokémon are scaled down to it
SPRITE_FRAMES = 16


def _fetch(url):
    """bytes, None if there's no such file, or raises OSError (try again later)."""
    try:
        with urllib.request.urlopen(url, timeout=10) as r:
            return r.read()
    except urllib.error.HTTPError as e:
        if e.code == 404:
            return None
        raise OSError(str(e))
    except urllib.error.URLError as e:
        raise OSError(str(e))


def _idle_anim(base):
    """(sheet png, frame w, h, durations) of a SpriteCollab folder's idle animation, or None."""
    xml = _fetch(base + 'AnimData.xml')
    if xml is None:
        return None
    anims = {a.findtext('Name'): a for a in ET.fromstring(xml).find('Anims')}
    name, seen = 'Idle', set()
    while name in anims and anims[name].find('CopyOf') is not None and name not in seen:
        seen.add(name)
        name = anims[name].findtext('CopyOf')
    a = anims.get(name)
    if a is None or a.find('FrameWidth') is None:
        return None
    sheet = _fetch(f'{base}{name}-Anim.png')
    if sheet is None:
        return None
    durations = [int(d.text) for d in a.find('Durations')]
    return sheet, int(a.findtext('FrameWidth')), int(a.findtext('FrameHeight')), durations


def ds_sprite(nat, shiny):
    """The species' SpriteCollab idle animation (the watch's sprites), facing the viewer, for the
    DSi's lists: 'S', width, height, frames, a duration per frame (1/60 s), a pad byte to keep it
    even, then each frame in DS 15-bit colour. Cropped to what's drawn, at most 32x32.
    Cached; b'' when SpriteCollab has none."""
    folder = os.path.join(DATA_DIR, 'sprites')
    path = os.path.join(folder, f'{nat:04d}{"s" if shiny else ""}-{SPRITE_MAX}.bin')
    if os.path.exists(path):
        return open(path, 'rb').read()
    with PORTRAIT_LOCK:
        try:
            anim = None
            for base in ([f'{SPRITES}{nat:04d}/0000/0001/'] if shiny else []) + [f'{SPRITES}{nat:04d}/']:
                anim = _idle_anim(base)
                if anim:
                    break
        except (OSError, ET.ParseError):
            return b''   # try again next time
        out = b''
        if anim:
            sheet, fw, fh, durations = anim
            w, h, rows = png.decode(sheet)
            n = min(len(durations), SPRITE_FRAMES, w // fw)
            frames = [[row[i * fw:(i + 1) * fw] for row in rows[:fh]] for i in range(n)]   # row 0: facing down
            xs = [x for f in frames for row in f for x, p in enumerate(row) if p[3] >= 128]
            ys = [y for f in frames for y, row in enumerate(f) if any(p[3] >= 128 for p in row)]
            if xs:
                x0, x1, y0, y1 = min(xs), max(xs) + 1, min(ys), max(ys) + 1
                cw, ch = x1 - x0, y1 - y0
                k = min(1.0, SPRITE_MAX / max(cw, ch))
                nw, nh = max(1, round(cw * k)), max(1, round(ch * k))
                pix = b''
                for f in frames:
                    crop = [row[x0:x1] for row in f[y0:y1]]
                    pix += png.to_ds(crop if k == 1 else png.scale(crop, cw, ch, nw, nh))
                head = bytes([ord('S'), nw, nh, n] + [max(1, min(255, d)) for d in durations[:n]])
                out = head + (b'\0' if len(head) % 2 else b'') + pix
        os.makedirs(folder, exist_ok=True)
        with open(path, 'wb') as f:
            f.write(out)   # empty: SpriteCollab has no sprite for it
        return out


# ---- the Pokédex (from the hack's docs: link/dex.py) and its maps (link/dexmap.py) ----

DEX = None
DEX_LOCK = threading.Lock()


def dex_data():
    global DEX
    with DEX_LOCK:
        if DEX is None or time.time() - DEX.get('fetched', 0) > dex.REFRESH:
            try:
                DEX = dex.load(os.path.join(DATA_DIR, 'cache'))
            except OSError as e:
                if DEX is None:
                    raise ApiError(f'The Pokedex needs the Boundless Black 2 docs once, and the Mac can\'t reach '
                                   f'them now ({e}).', 503)
        return DEX


def ds_dex_list():
    """Every entry: D, key, number, name, types, base stats, whether the docs say where to find it."""
    d = dex_data()
    lines = ['OK\t' + str(len(d['mons']))]
    for m in d['mons']:
        t = m['t'] + [-1] * (2 - len(m['t']))
        lines.append(ds_line('D', m['k'], m['d'], m['n'], t[0], t[1], ','.join(map(str, m['s'])),
                             1 if d['where'].get(m['k']) else 0))
    return lines


def ds_dex_entry(k):
    """One entry: E (the entry), V (each evolution link around it, with what it takes),
    W (each place to find it, with where it is on the map)."""
    d = dex_data()
    m = d['byk'].get(k)
    if not m:
        raise ApiError('That Pokemon isn\'t in the Pokedex.', 404)
    t = m['t'] + [-1] * (2 - len(m['t']))
    lines = ['OK', ds_line('E', m['k'], m['d'], m['n'], t[0], t[1], ','.join(map(str, m['s'])),
                           '|'.join(m['a']), m['h'])]
    for a, b, how in dex.family(d, k):
        ma, mb = d['byk'].get(a), d['byk'].get(b)
        if ma and mb:
            lines.append(ds_line('V', a, ma['d'], ma['n'], b, mb['d'], mb['n'], how))
    for r in d['where'].get(k, []):
        spot = dexmap.locate(r['place'], r.get('phase') == 'Johto' or None)
        region, x, y = spot or ('-', -1, -1)
        lines.append(ds_line('W', region, x, y, r['place'], r['detail'], r.get('phase', ''), r.get('note', '')))
    return lines


def ds_map(region):
    """A region's map for the Pokédex, DS 15-bit colour, as dexmap draws it. Cached."""
    if region not in dexmap.REGIONS:
        raise ApiError('No such map.', 404)
    folder = os.path.join(DATA_DIR, 'maps')
    path = os.path.join(folder, f'{region}-{dexmap.W}x{dexmap.H}-{dexmap.VERSION}.bin')
    if os.path.exists(path):
        return open(path, 'rb').read()
    with DEX_LOCK:
        if not os.path.exists(path):
            out = dexmap.render(region)
            os.makedirs(folder, exist_ok=True)
            with open(path + '.tmp', 'wb') as f:
                f.write(out)
            os.replace(path + '.tmp', path)
    return open(path, 'rb').read()


def watch_dex(have):
    """The Pokédex for the watch, compact: names and types of every entry, the
    evolution links (with what each takes) and where to find each one, without
    repeats. The watch keeps it; `have` is the version it has (then only that)."""
    d = dex_data()
    version = int(d.get('fetched', 0))
    if have == version:
        return {'version': version, 'same': True}
    where = {}
    for k, rows in d['where'].items():
        seen, out = set(), []
        for r in rows:
            row = [r['place'], r['detail'], r.get('phase', ''), r.get('kind', ''), r.get('note', '')]
            if tuple(row) not in seen:
                seen.add(tuple(row))
                out.append(row)
        where[k] = out
    return {'version': version, 'source': d.get('source', ''), 'types': d['types'],
            'mons': [[m['k'], m['d'], m['n'], m['t']] for m in d['mons']],
            'edges': d['edges'], 'where': where}


def dex_warm():
    """Read the docs and draw the maps in the background, so the DSi doesn't wait for them."""
    for job in (dex_data, lambda: ds_map('U'), lambda: ds_map('J')):
        try:
            job()
        except (ApiError, OSError):
            pass


def ds_card():
    """The SD card that holds the DSi's games, if one is plugged in."""
    for v in sorted(glob.glob('/Volumes/*')):
        if os.path.isdir(os.path.join(v, 'roms', 'nds')) or os.path.isdir(os.path.join(v, '_nds')):
            return v
    return None


def ds_setup(card=None):
    """Put the DSi app and its settings (address, token) on the SD card."""
    card = card or ds_card()
    if not card or not os.path.isdir(card):
        raise SystemExit('Plug in the DSi\'s SD card first (or pass its folder: --ds-setup /Volumes/NAME).')
    host, ip = mac_addresses()
    folder = os.path.join(card, 'tamapoke')
    os.makedirs(folder, exist_ok=True)
    ini = os.path.join(folder, 'link.ini')
    keep = []
    if os.path.exists(ini):   # keep what the DSi app wrote (the save it uses)
        keep = [ln for ln in open(ini, encoding='ascii', errors='ignore').read().splitlines()
                if ln.startswith('save=')]
    with open(ini, 'w', encoding='ascii') as f:
        f.write('\n'.join(['# TamaPoke Link for DSi: how to reach the Mac. Written by link/server.py --ds-setup.',
                           f'host={ip or ""}', f'port={PORT}', f'token={ds_token()}'] + keep) + '\n')
    print(f'wrote {ini} (Mac at {ip}:{PORT})')
    rom_path = find_rom(None)
    if rom_path:   # the game's tables, read again (move types for the DSi's move cards)
        try:
            rom.load(rom_path, NATIONAL, os.path.join(DATA_DIR, 'cache'))
            print(f'read the game tables from {os.path.basename(rom_path)}')
        except (OSError, ValueError) as e:
            print(f'could not read the game tables from the ROM: {e}')
    nds = os.path.join(REPO, 'ds', 'TamaPokeLink.nds')
    if os.path.exists(nds):
        dest = os.path.join(card, 'roms', 'nds') if os.path.isdir(os.path.join(card, 'roms', 'nds')) else card
        shutil.copyfile(nds, os.path.join(dest, 'TamaPokeLink.nds'))
        print(f'copied TamaPokeLink.nds to {dest}')
    else:
        print('ds/TamaPokeLink.nds isn\'t built yet: run ds/build.sh, then this again')


def ds_discovery(port):
    """Answer the DSi app's broadcast "where is the Mac?" (UDP, same port)."""
    try:
        sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        sock.bind(('0.0.0.0', port))
    except OSError:
        return
    while True:
        try:
            msg, addr = sock.recvfrom(64)
            if msg.strip() == b'TAMAPOKE-LINK?':
                sock.sendto(f'TAMAPOKE-LINK\t{port}'.encode(), addr)
        except OSError:
            time.sleep(1)


class Handler(BaseHTTPRequestHandler):
    server_version = 'TamaPokeLink/1'

    def log_message(self, fmt, *args):
        if os.environ.get('TAMAPOKE_LINK_VERBOSE'):
            super().log_message(fmt, *args)

    # -- plumbing

    def _local(self):
        return self.client_address[0] in ('127.0.0.1', '::1', '::ffff:127.0.0.1')

    def _host_ok(self):
        host = (self.headers.get('Host') or '').split(':')[0]
        return host in ('localhost', '127.0.0.1', '[::1]')

    def _send(self, status, body, ctype='application/json; charset=utf-8'):
        if not isinstance(body, bytes):
            body = json.dumps(body, ensure_ascii=False).encode()
        self.send_response(status)
        self.send_header('Content-Type', ctype)
        self.send_header('Content-Length', str(len(body)))
        self.send_header('Cache-Control', 'no-store')
        self.send_header('X-Content-Type-Options', 'nosniff')
        self.end_headers()
        self.wfile.write(body)

    def _json(self):
        n = int(self.headers.get('Content-Length') or 0)
        if n > 64 * 1024:
            raise ApiError('too large', 413)
        try:
            return json.loads(self.rfile.read(n) or b'{}')
        except ValueError:
            raise ApiError('bad JSON')

    def _run(self, fn):
        try:
            with STATE.lock:
                self._send(200, fn())
        except ApiError as e:
            self._send(e.status, {'error': str(e)})
        except (savefile.SaveError, OSError, ValueError, KeyError) as e:
            self._send(400, {'error': str(e)})

    # -- routes

    def do_GET(self):
        path = self.path.split('?')[0]
        if path.startswith('/api/watch/'):
            return self._send(405, {'error': 'use POST'})
        if not (self._local() and self._host_ok()):
            return self._send(403, {'error': 'The page only opens on this Mac.'})
        if path in ('/', '/index.html'):
            with open(os.path.join(HERE, 'web', 'index.html'), 'rb') as f:
                return self._send(200, f.read(), 'text/html; charset=utf-8')
        if path == '/api/state':
            return self._run(self.state)
        self._send(404, {'error': 'not found'})

    # -- the DSi app (plain text, see "the DSi app" above)

    def _ds(self, path):
        if not secrets.compare_digest(self.headers.get('X-TamaPoke-Token', ''), ds_token()):
            return self._send(401, b'ERR\tWrong token: put the SD card in the Mac and run server.py --ds-setup\n',
                              'text/plain; charset=ascii')
        q = {k: v[-1] for k, v in urllib.parse.parse_qs(self.path.partition('?')[2]).items()}
        n = int(self.headers.get('Content-Length') or 0)
        if path not in ('/api/ds/portrait', '/api/ds/sprite', '/api/ds/map', '/api/ds/dex'):   # one line per request, to see how far it gets
            ds_log(f'{path[8:]}' + (f' (receiving {n:,} bytes)' if n else ''))
        if n > DS_SAVE_MAX:
            return self._send(413, b'ERR\tThat file is too big to be a save\n', 'text/plain; charset=ascii')
        body = self.rfile.read(n) if n else b''
        routes = {'/api/ds/hello': self.ds_hello, '/api/ds/open': self.ds_open, '/api/ds/link': self.ds_link,
                  '/api/ds/prepare': self.ds_prepare, '/api/ds/commit': self.ds_commit,
                  '/api/ds/abort': self.ds_abort, '/api/ds/settle': self.ds_settle,
                  '/api/ds/recall': self.ds_recall, '/api/ds/portrait': self.ds_portrait,
                  '/api/ds/sprite': self.ds_sprite, '/api/ds/dex': self.ds_dex, '/api/ds/map': self.ds_map}
        fn = routes.get(path)
        if not fn:
            return self._send(404, b'ERR\tnot found\n', 'text/plain; charset=ascii')
        try:
            if fn in (self.ds_portrait, self.ds_sprite, self.ds_map):   # binary, slow the first time: outside the lock
                return self._send(200, fn(q, body), 'application/octet-stream')
            if fn == self.ds_dex:   # reads the docs the first time: outside the lock too
                lines = fn(q, body)
                ds_log(f'dex {q.get("k", "list")} -> ok')
                return self._send(200, ('\n'.join(lines) + '\n').encode('ascii', 'replace'),
                                  'text/plain; charset=ascii')
            with STATE.lock:
                STATE.d.setdefault('dsPending', [])
                lines = fn(q, body)
            status = 200
        except ApiError as e:
            status, lines = e.status, ['ERR\t' + ds_text(e)]
        except (savefile.SaveError, OSError, ValueError, KeyError, png.PNGError) as e:
            status, lines = 400, ['ERR\t' + ds_text(e)]
        if path not in ('/api/ds/portrait', '/api/ds/sprite', '/api/ds/map', '/api/ds/dex'):
            ds_log(f'{path[8:]} -> {lines[0][:80] if status != 200 else "ok"}')
        self._send(status, ('\n'.join(lines) + '\n').encode('ascii', 'replace'), 'text/plain; charset=ascii')

    def ds_hello(self, q, body):
        return ['OK\tTamaPoke Link'] + ds_link_lines()

    def ds_open(self, q, body):
        """The DSi sends its save: settle what it wrote last time, then keep it as a session."""
        h = hashlib.sha256(body).hexdigest()
        ds_settle(h, q.get('op') or None, q.get('written') == '1')
        sv = savefile.Save(data=body)
        name = os.path.basename(q.get('name') or 'save.sav')
        sid = uuid.uuid4().hex[:12]
        for old in sorted(DS_SESSIONS, key=lambda k: DS_SESSIONS[k]['at'])[:-(DS_MAX_SESSIONS - 1)]:
            del DS_SESSIONS[old]
        DS_SESSIONS[sid] = {'id': sid, 'name': name, 'data': body, 'next': {}, 'at': time.time()}
        STATE.d['ds'] = {'at': time.time(), 'save': name, 'trainer': sv.trainer()['name']}
        STATE.save()
        ds_keep(body)
        return ['OK\t' + sid] + ds_save_lines(sv) + ds_link_lines()

    def ds_link(self, q, body):
        if q.get('s') in DS_SESSIONS:
            DS_SESSIONS[q['s']]['at'] = time.time()
            STATE.d['ds'] = dict(STATE.d.get('ds') or {}, at=time.time())
        return ['OK'] + ds_link_lines()

    def ds_prepare(self, q, body):
        sess = ds_session(q.get('s'))
        op, new = ds_prepare(sess, q.get('kind'), q)
        patches = ds_patches(sess['data'], new)
        out = [f'OK\t{op}\t{zlib.crc32(new) & 0xFFFFFFFF:08x}\t{len(new)}\t{len(patches)}']
        out += [f'X\t{off:x}\t{data.hex()}' for off, data in patches]
        return out

    def ds_commit(self, q, body):
        sess = ds_session(q.get('s'))
        op = q.get('op')
        p = next((p for p in STATE.d['dsPending'] if p['op'] == op), None)
        new = sess['next'].pop(op, None)
        if not p or new is None:
            raise ApiError('That change was already settled.', 409)
        ds_commit(p)
        sess['data'] = new
        STATE.save()
        ds_keep(new)
        return ['OK'] + ds_save_lines(savefile.Save(data=new)) + ds_link_lines()

    def ds_abort(self, q, body):
        STATE.d['dsPending'] = [p for p in STATE.d['dsPending'] if p['op'] != q.get('op')]
        for sess in DS_SESSIONS.values():
            sess['next'].pop(q.get('op'), None)
        STATE.save()
        return ['OK'] + ds_link_lines()

    def ds_settle(self, q, body):
        """A change the DSi journaled last time: commit it if the card was written, else drop it."""
        ds_settle(None, q.get('op'), q.get('written') == '1')
        return ['OK']

    def ds_recall(self, q, body):
        slot = int(q.get('slot', -1))
        if q.get('cancel') == '1':
            self.recall_cancel({'slot': slot})
        else:
            self.recall({'slot': slot})
        return ['OK'] + ds_link_lines()

    def ds_portrait(self, q, body):
        return ds_portrait(int(q.get('n', 0)), q.get('shiny') == '1')

    def ds_sprite(self, q, body):
        return ds_sprite(int(q.get('n', 0)), q.get('shiny') == '1')

    def ds_dex(self, q, body):
        return ds_dex_entry(q['k']) if q.get('k') else ds_dex_list()

    def ds_map(self, q, body):
        return ds_map(q.get('r', ''))

    def do_POST(self):
        path = self.path.split('?')[0]
        if path.startswith('/api/ds/'):
            return self._ds(path)
        if path.startswith('/api/watch/'):
            if not secrets.compare_digest(self.headers.get('X-TamaPoke-Token', ''), STATE.token):
                return self._send(401, {'error': 'wrong token: rebuild the watch app after --watch-config'})
            if path == '/api/watch/dex':   # may read the docs the first time: outside the state lock
                try:
                    return self._send(200, watch_dex(self._json().get('have')))
                except ApiError as e:
                    return self._send(e.status, {'error': str(e)})
            routes = {'/api/watch/sync': self.watch_sync, '/api/watch/ack': self.watch_ack,
                      '/api/watch/deposit': self.watch_deposit}
        else:
            # the page's own actions: this Mac only, and not from other websites
            if not (self._local() and self._host_ok() and self.headers.get('X-TamaPoke') == '1'):
                return self._send(403, {'error': 'forbidden'})
            routes = {'/api/send-to-watch': self.send_to_watch, '/api/outbox/cancel': self.outbox_cancel,
                      '/api/inbox/deposit': self.inbox_deposit, '/api/inbox/discard': self.inbox_discard,
                      '/api/watch-recall': self.recall,
                      '/api/recall/cancel': self.recall_cancel, '/api/settings': self.settings}
        fn = routes.get(path)
        if not fn:
            return self._send(404, {'error': 'not found'})
        body = self._json()
        self._run(lambda: fn(body))

    # -- page

    def state(self):
        host, ip = mac_addresses()
        return {
            'save': page_view(),
            'outbox': [{k: v for k, v in o.items() if k != 'raw'} for o in STATE.d['outbox']],
            'inbox': [{'id': i['id'], 'at': i['at'], **i['preview']} for i in STATE.d['inbox']],
            'watch': STATE.d['watch'],
            'recalls': STATE.d['recalls'],
            'log': STATE.d['log'][:12],
            'link': {'host': host, 'ip': ip, 'port': PORT,
                     'configured': os.path.exists(WATCH_XCCONFIG)},
            'paths': {'save': STATE.d.get('savePath'), 'rom': STATE.d.get('romPath')},
            'ds': STATE.d.get('ds'),
            'dsPending': len(STATE.d.get('dsPending') or []),
        }

    def send_to_watch(self, body):
        sv = open_save()
        plain, t = take(sv, body.get('where'))
        write_save(sv)
        v = visitor_payload(plain, t, str(uuid.uuid4()))
        v['from'] = body['where']
        STATE.d['outbox'].append(v)
        STATE.note(f'{v["nickname"]} left the save for the watch')
        STATE.save()
        return {'ok': True, 'id': v['id']}

    def outbox_cancel(self, body):
        items = [o for o in STATE.d['outbox'] if o['id'] == body.get('id')]
        if not items:
            raise ApiError('it already went to the watch')
        o = items[0]
        if o['id'] in ds_reserved():
            raise ApiError('the DSi is putting it back right now')
        prefer = o['from'][1] if o.get('from') and o['from'][0] == 'box' else None
        sv = open_save()
        b, s = put(sv, base64.b64decode(o['raw']), prefer)
        write_save(sv)
        STATE.d['outbox'].remove(o)
        STATE.note(f'{o["nickname"]} went back to box {b + 1}')
        STATE.save()
        return {'ok': True, 'box': b, 'slot': s}

    def inbox_deposit(self, body):
        ids = set(body.get('ids') or ([body['id']] if body.get('id') else [])) - ds_reserved()
        sv = open_save()
        done = deposit(sv, ids, body.get('box'))
        write_save(sv)
        deposited(done)
        STATE.save()
        return {'ok': True, 'count': len(done)}

    def inbox_discard(self, body):
        """Remove Pokémon from the inbox without putting them in the save (a copy
        sent twice). The watch can't send them again."""
        ids = set(body.get('ids') or ([body['id']] if body.get('id') else [])) - ds_reserved()
        gone = [i for i in STATE.d['inbox'] if i['id'] in ids]
        if not gone:
            raise ApiError('nothing to remove')
        for item in gone:
            STATE.d['inbox'] = [i for i in STATE.d['inbox'] if i['id'] != item['id']]
            STATE.d['deposited'] = (taken_ids(item) + STATE.d['deposited'])[:300]
            STATE.note(f'{item["preview"]["nick"] or item["preview"]["speciesName"]} (Lv {item["preview"]["level"]}) '
                       'was removed from the inbox')
        STATE.save()
        return {'ok': True, 'count': len(gone)}

    def recall(self, body):
        slot = int(body.get('slot', -1))
        team = (STATE.d['watch'] or {}).get('team') or []
        pet = next((p for p in team if p.get('slot') == slot), None)
        if not pet or pet.get('isEgg'):
            raise ApiError('no Pokémon in that watch slot')
        STATE.d['recalls'] = [r for r in STATE.d['recalls'] if r['slot'] != slot]
        STATE.d['recalls'].append({'slot': slot, 'species': pet['species'], 'name': pet.get('name')})
        STATE.save()
        return {'ok': True}

    def recall_cancel(self, body):
        STATE.d['recalls'] = [r for r in STATE.d['recalls'] if r['slot'] != body.get('slot')]
        STATE.save()
        return {'ok': True}

    def settings(self, body):
        for key in ('savePath', 'romPath'):
            if key in body:
                v = (body[key] or '').strip() or None
                if v and not os.path.exists(v):
                    raise ApiError(f'no such file: {v}')
                STATE.d[key] = v
        STATE.save()
        return {'ok': True}

    # -- watch

    @staticmethod
    def _team(raw):
        team = [p for p in raw if isinstance(p, dict)][:WATCH_TEAM_MAX]
        for p in team:
            p['speciesName'] = 'Egg' if p.get('isEgg') else NATIONAL.get(int(p.get('species') or 0), '?')
        return team

    def watch_sync(self, body):
        team = self._team(body.get('team') or [])
        have = set(body.get('have') or [])
        STATE.d['watch'] = {'team': team, 'at': time.time()}
        arrived = [o for o in STATE.d['outbox'] if o['id'] in have]
        for o in arrived:
            STATE.d['outbox'].remove(o)
            STATE.note(f'{o["nickname"]} arrived on the watch')
        # a recall is done once that pet isn't in its slot any more
        STATE.d['recalls'] = [r for r in STATE.d['recalls']
                              if any(p.get('slot') == r['slot'] and p.get('species') == r['species'] for p in team)]
        STATE.save()
        held = ds_reserved()  # being put back in the save on the DSi right now
        return {'outbox': [o for o in STATE.d['outbox'] if o['id'] not in held], 'recalls': STATE.d['recalls']}

    def watch_ack(self, body):
        if isinstance(body.get('team'), list):
            STATE.d['watch'] = {'team': self._team(body['team']), 'at': time.time()}
        ids = set(body.get('ids') or [])
        for o in [o for o in STATE.d['outbox'] if o['id'] in ids]:
            STATE.d['outbox'].remove(o)
            STATE.note(f'{o["nickname"]} arrived on the watch')
        STATE.save()
        return {'ok': True}

    def watch_deposit(self, body):
        pid = str(body.get('id') or '')
        if not pid:
            raise ApiError('missing id')
        if pid in STATE.d['deposited'] or any(i['id'] == pid for i in STATE.d['inbox']):
            return {'ok': True}  # a retry: already here
        uid = body.get('uid')
        if uid and (f'uid:{uid}' in STATE.d['deposited'] or any(i['pkg'].get('uid') == uid for i in STATE.d['inbox'])):
            return {'ok': True}  # the same pet, from the watch and the iPhone: once is enough
        if not body.get('species'):
            raise ApiError('missing species')
        if body.get('raw'):
            plain = base64.b64decode(body['raw'])
            if len(plain) != gen5.SIZE or gen5.checksum(plain) != int.from_bytes(plain[6:8], 'little'):
                raise ApiError('damaged Pokémon data')
        item = {'id': pid, 'at': time.time(), 'pkg': body, 'preview': inbox_preview(body)}
        STATE.d['inbox'].append(item)
        STATE.d['recalls'] = [r for r in STATE.d['recalls'] if r['slot'] != body.get('slot')]
        name = item["preview"]["nick"] or item["preview"]["speciesName"]
        STATE.note(f'{name} was caught on the watch' if body.get('caught') else f'{name} came from the watch')
        STATE.save()
        return {'ok': True}


def main():
    ap = argparse.ArgumentParser(description=__doc__.split('\n\n')[0])
    ap.add_argument('--port', type=int, default=PORT)
    ap.add_argument('--watch-config', action='store_true', help='write watch/Link.xcconfig and exit')
    ap.add_argument('--ds-setup', nargs='?', const='', metavar='CARD',
                    help='put the DSi app and its settings on the SD card (found by itself, or its folder) and exit')
    ap.add_argument('--no-browser', action='store_true')
    args = ap.parse_args()
    if args.watch_config:
        write_watch_config()
        return
    if args.ds_setup is not None:
        ds_setup(args.ds_setup or None)
        return
    srv = ThreadingHTTPServer(('0.0.0.0', args.port), Handler)
    threading.Thread(target=ds_discovery, args=(args.port,), daemon=True).start()
    threading.Thread(target=dex_warm, daemon=True).start()
    host, ip = mac_addresses()
    print(f'TamaPoke Link: http://localhost:{args.port}  (the watch and the DSi reach it at {ip or host}:{args.port})')
    if not args.no_browser:
        threading.Timer(0.5, lambda: webbrowser.open(f'http://localhost:{args.port}')).start()
    try:
        srv.serve_forever()
    except KeyboardInterrupt:
        pass


if __name__ == '__main__':
    main()
