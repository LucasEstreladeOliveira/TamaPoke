#!/usr/bin/env python3
"""TamaPoke Link: move Pokémon between a Pokémon Boundless Black 2 save and
the TamaPoke Apple Watch app.

  python3 link/server.py                 # start, and open the page in the browser
  python3 link/server.py --watch-config  # write watch/Link.xcconfig (then rebuild the watch app)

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
import json
import os
import random
import re
import secrets
import subprocess
import sys
import threading
import time
import uuid
import webbrowser
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import gen5  # noqa: E402
import rom  # noqa: E402
import savefile  # noqa: E402

REPO = os.path.dirname(HERE)
DEX_HEADER = os.path.join(REPO, 'watch', 'Engine', 'dex_national.h')
WATCH_XCCONFIG = os.path.join(REPO, 'watch', 'Link.xcconfig')
DATA_DIR = os.environ.get('TAMAPOKE_LINK_DATA') or os.path.expanduser('~/Library/Application Support/TamaPoke Link')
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
    if ROMDATA is None:
        ROMDATA = rom.load_cached(os.path.join(DATA_DIR, 'cache'))
    return ROMDATA


class Tables:
    def __init__(self, data):
        self.d = data
        self.to_nat = {int(k): v for k, v in data['toNational'].items()}
        self.from_nat = {v: k for k, v in self.to_nat.items()}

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


def save_view():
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


def take_from_save(where):
    sv = open_save()
    t = Tables(romdata(sv.path))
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
    write_save(sv)
    return plain, t


def put_in_save(plain, prefer_box=None):
    sv = open_save()
    spot = sv.first_empty(prefer_box)
    if spot is None:
        raise savefile.SaveError('Every box is full.')
    sv.put_box(plain, *spot)
    write_save(sv)
    return spot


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

    # raised on the watch: a new Pokémon, met through a link trade, OT is you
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
        met_date=(today.year - 2000, today.month, today.day))
    if nick:
        plain = gen5.set_nickname(plain, nick)
    return plain


def inbox_preview(pkg):
    nat = int(pkg.get('species', 0))
    return {'species': nat, 'speciesName': NATIONAL.get(nat, '?'), 'level': int(pkg.get('level', 1)),
            'shiny': bool(pkg.get('shiny')), 'nick': pkg.get('nick') or '', 'fromSave': bool(pkg.get('raw'))}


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

    def do_POST(self):
        path = self.path.split('?')[0]
        if path.startswith('/api/watch/'):
            if not secrets.compare_digest(self.headers.get('X-TamaPoke-Token', ''), STATE.token):
                return self._send(401, {'error': 'wrong token: rebuild the watch app after --watch-config'})
            routes = {'/api/watch/sync': self.watch_sync, '/api/watch/ack': self.watch_ack,
                      '/api/watch/deposit': self.watch_deposit}
        else:
            # the page's own actions: this Mac only, and not from other websites
            if not (self._local() and self._host_ok() and self.headers.get('X-TamaPoke') == '1'):
                return self._send(403, {'error': 'forbidden'})
            routes = {'/api/send-to-watch': self.send_to_watch, '/api/outbox/cancel': self.outbox_cancel,
                      '/api/inbox/deposit': self.inbox_deposit, '/api/watch-recall': self.recall,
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
            'save': save_view(),
            'outbox': [{k: v for k, v in o.items() if k != 'raw'} for o in STATE.d['outbox']],
            'inbox': [{'id': i['id'], 'at': i['at'], **i['preview']} for i in STATE.d['inbox']],
            'watch': STATE.d['watch'],
            'recalls': STATE.d['recalls'],
            'log': STATE.d['log'][:12],
            'link': {'host': host, 'ip': ip, 'port': PORT,
                     'configured': os.path.exists(WATCH_XCCONFIG)},
            'paths': {'save': STATE.d.get('savePath'), 'rom': STATE.d.get('romPath')},
        }

    def send_to_watch(self, body):
        where = body.get('where')
        if not (isinstance(where, list) and where and where[0] in ('party', 'box')):
            raise ApiError('which Pokémon?')
        plain, t = take_from_save(where)
        v = visitor_payload(plain, t, str(uuid.uuid4()))
        v['from'] = where
        STATE.d['outbox'].append(v)
        STATE.note(f'{v["nickname"]} left the save for the watch')
        STATE.save()
        return {'ok': True, 'id': v['id']}

    def outbox_cancel(self, body):
        items = [o for o in STATE.d['outbox'] if o['id'] == body.get('id')]
        if not items:
            raise ApiError('it already went to the watch')
        o = items[0]
        prefer = o['from'][1] if o.get('from') and o['from'][0] == 'box' else None
        b, s = put_in_save(base64.b64decode(o['raw']), prefer)
        STATE.d['outbox'].remove(o)
        STATE.note(f'{o["nickname"]} went back to box {b + 1}')
        STATE.save()
        return {'ok': True, 'box': b, 'slot': s}

    def inbox_deposit(self, body):
        ids = body.get('ids') or ([body['id']] if body.get('id') else [])
        prefer = body.get('box')
        sv = open_save()
        t = Tables(romdata(sv.path))
        trainer = sv.trainer()
        done = []
        for item in [i for i in STATE.d['inbox'] if i['id'] in ids]:
            plain = from_watch(item['pkg'], t, trainer)
            spot = sv.first_empty(prefer)
            if spot is None:
                break
            sv.put_box(plain, *spot)
            done.append((item, spot))
        if not done:
            raise ApiError('nothing to put away (or the boxes are full)')
        write_save(sv)
        for item, (b, s) in done:
            STATE.d['inbox'].remove(item)
            STATE.d['deposited'] = ([item['id']] + STATE.d['deposited'])[:300]
            STATE.note(f'{item["preview"]["nick"] or item["preview"]["speciesName"]} is in box {b + 1}')
        STATE.save()
        return {'ok': True, 'count': len(done)}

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
        return {'outbox': [o for o in STATE.d['outbox']], 'recalls': STATE.d['recalls']}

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
        if not body.get('species'):
            raise ApiError('missing species')
        if body.get('raw'):
            plain = base64.b64decode(body['raw'])
            if len(plain) != gen5.SIZE or gen5.checksum(plain) != int.from_bytes(plain[6:8], 'little'):
                raise ApiError('damaged Pokémon data')
        item = {'id': pid, 'at': time.time(), 'pkg': body, 'preview': inbox_preview(body)}
        STATE.d['inbox'].append(item)
        STATE.d['recalls'] = [r for r in STATE.d['recalls'] if r['slot'] != body.get('slot')]
        STATE.note(f'{item["preview"]["nick"] or item["preview"]["speciesName"]} came from the watch')
        STATE.save()
        return {'ok': True}


def main():
    ap = argparse.ArgumentParser(description=__doc__.split('\n\n')[0])
    ap.add_argument('--port', type=int, default=PORT)
    ap.add_argument('--watch-config', action='store_true', help='write watch/Link.xcconfig and exit')
    ap.add_argument('--no-browser', action='store_true')
    args = ap.parse_args()
    if args.watch_config:
        write_watch_config()
        return
    srv = ThreadingHTTPServer(('0.0.0.0', args.port), Handler)
    host, ip = mac_addresses()
    print(f'TamaPoke Link: http://localhost:{args.port}  (the watch reaches it at {host or ip}:{args.port})')
    if not args.no_browser:
        threading.Timer(0.5, lambda: webbrowser.open(f'http://localhost:{args.port}')).start()
    try:
        srv.serve_forever()
    except KeyboardInterrupt:
        pass


if __name__ == '__main__':
    main()
