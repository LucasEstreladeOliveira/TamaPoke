#!/usr/bin/env python3
"""Replay one scripted session against link/server.py and the Rust core (the
host build), and compare every answer: status, Content-Length and body, byte
for byte. Both run with the same fixed clock, date, UUIDs and random seed.

  python3 esp32/tests/replay.py            # exits 1 on any difference

Every save the DSi would write is also checked: the patches applied to the old
file give the announced length and CRC-32, and the result passes validate().
"""
import base64
import json
import os
import shutil
import socket
import subprocess
import sys
import tempfile
import time
import zlib

HERE = os.path.dirname(os.path.abspath(__file__))
ESP32 = os.path.dirname(HERE)
REPO = os.path.dirname(ESP32)
sys.path.insert(0, os.path.join(REPO, 'link'))
import savefile  # noqa: E402

FX = os.path.join(HERE, 'fixtures')
SEED, NOW, DATE = 20261217, 1797400000.0, '2026-12-17'
WT, DT = 'watch-test-token-123', 'ds-test-token-456'
PY_PORT, RS_PORT = 8651, 8652


def http(port, method, path, body=b'', token=None, length=None, timeout=30):
    """A request the way the DSi sends it (HTTP/1.0, closes) -> (status, length header, body)."""
    s = socket.create_connection(('127.0.0.1', port), timeout=timeout)
    head = f'{method} {path} HTTP/1.0\r\nHost: link\r\nUser-Agent: TamaPokeLink-DSi/1\r\n'
    if token is not None:
        head += f'X-TamaPoke-Token: {token}\r\n'
    head += f'Content-Type: application/octet-stream\r\nContent-Length: {len(body) if length is None else length}\r\nConnection: close\r\n\r\n'
    s.sendall(head.encode() + (body if length is None else b''))
    buf = b''
    while True:
        try:
            k = s.recv(65536)
        except ConnectionResetError:
            break
        if not k:
            break
        buf += k
    s.close()
    hdr, _, data = buf.partition(b'\r\n\r\n')
    lines = hdr.decode('latin-1').split('\r\n')
    status = int(lines[0].split()[1]) if lines and lines[0].startswith('HTTP/') else 0
    clen = next((int(l.split(':', 1)[1]) for l in lines if l.lower().startswith('content-length:')), None)
    return status, clen, data


class Replay:
    def __init__(self):
        self.diffs, self.checks, self.py_crashes = [], 0, []

    def both(self, label, method, path, body=b'', token=DT, **kw):
        a = http(PY_PORT, method, path, body, token, **kw)
        b = http(RS_PORT, method, path, body, token, **kw)
        self.checks += 1
        if a[0] == 0 and b[0] in (400, 413):
            # link/server.py raised an exception it doesn't catch and closed the
            # connection without answering; the core answers the error instead
            self.py_crashes.append((label, b))
            print(f'py!!  {label}  (Python dropped the connection; Rust: {b[0]} {b[2][:60]!r})')
            return b
        if a != b:
            self.diffs.append((label, a, b))
            print(f'DIFF  {label}')
            for x, y in zip(a, b):
                if x != y:
                    xs, ys = (x[:2000], y[:2000]) if isinstance(x, bytes) else (x, y)
                    print('   python:', xs)
                    print('   rust:  ', ys)
                    if isinstance(x, bytes):
                        i = next((k for k in range(min(len(x), len(y))) if x[k] != y[k]), min(len(x), len(y)))
                        print(f'   first difference at byte {i}: python {x[max(0, i - 60):i + 60]!r}')
                        print(f'                               rust   {y[max(0, i - 60):i + 60]!r}')
        else:
            print(f'same  {label}  ({a[0]}, {len(a[2])} bytes)')
        return a

    def rust_only(self, label, expect, route, query=''):
        """What only the device does (art never fetched: "try again later")."""
        b = http(RS_PORT, 'POST', f'/api/ds/{route}?{query}', b'', DT)
        self.checks += 1
        ok = b[0] == expect
        print(f'{"rust " if ok else "WRONG"} {label}  ({b[0]} {b[2][:70]!r})')
        if not ok:
            self.diffs.append((label, None, b))

    def ds(self, label, route, query='', body=b'', **kw):
        return self.both(label, 'POST', f'/api/ds/{route}' + (f'?{query}' if query else ''), body, **kw)

    def watch(self, label, route, obj=None, raw=None, token=WT, **kw):
        body = raw if raw is not None else json.dumps(obj or {}).encode()
        return self.both(label, 'POST', f'/api/watch/{route}', body, token=token, **kw)


def apply(save, answer):
    """The DSi's link_apply: patch lines -> new bytes, checked against the CRC and length."""
    lines = answer.decode().split('\n')
    _, op, crc, length, n = lines[0].split('\t')
    out = bytearray(save)
    got = 0
    for ln in lines[1:]:
        if ln.startswith('X\t'):
            _, off, data = ln.split('\t')
            b = bytes.fromhex(data)
            out[int(off, 16):int(off, 16) + len(b)] = b
            got += 1
    assert got == int(n), 'patch count'
    assert len(out) == int(length), 'length'
    assert zlib.crc32(out) & 0xFFFFFFFF == int(crc, 16), 'CRC-32'
    savefile.Save(data=bytes(out))   # validate
    return op, bytes(out)


def first(answer):
    return answer[2].decode().split('\n')[0]


def script(r):
    save = open(os.path.join(FX, 'test.sav'), 'rb').read()
    # ---- errors before anything
    r.ds('hello without a token', 'hello', token=None)
    r.ds('hello, wrong token', 'hello', token='nope')
    r.ds('unknown DSi route', 'nothing')
    r.ds('a body too big to be a save', 'open', 'name=x.sav', length=3 * 1024 * 1024)
    r.ds('prepare without a session', 'prepare', 's=000000000000&kind=send&where=party:0')
    r.ds('hello', 'hello')
    r.watch('watch route with GET', 'sync', method_get=True) if False else r.both('watch GET', 'GET', '/api/watch/sync', token=WT)
    r.watch('watch, wrong token', 'sync', {}, token='nope')
    r.watch('watch, unknown route', 'nothing', {})
    r.watch('watch, bad JSON', 'sync', raw=b'{nope')
    # ---- the DSi opens its save
    a = r.ds('open', 'open', 'name=roms%2Fnds%2Fsaves%2FBoundless+Black+2.sav', save)
    sid = first(a).split('\t')[1]
    r.ds('link', 'link', f's={sid}')
    r.ds('link, unknown session', 'link', 's=nope')
    r.ds('open a damaged save', 'open', 'name=bad.sav', save[:1000] + b'\x01' + save[1001:])
    r.ds('open a short file', 'open', 'name=short.sav', save[:5000])
    seal = bytearray(save); seal[0x80040] ^= 1
    r.ds('open a save whose seal is off', 'open', 'name=seal.sav', bytes(seal))
    mirror = bytearray(save); mirror[0xC5500] ^= 1
    r.ds('open a save whose copies differ', 'open', 'name=mirror.sav', bytes(mirror))
    # ---- send from the party, then from a box
    a = r.ds('prepare send party:0', 'prepare', f's={sid}&kind=send&where=party:0')
    op, save = apply(save, a[2])
    r.ds('commit send party:0', 'commit', f's={sid}&op={op}')
    r.ds('commit it again', 'commit', f's={sid}&op={op}')
    a = r.ds('prepare send box:0:0', 'prepare', f's={sid}&kind=send&where=box:0:0')
    op, save = apply(save, a[2])
    r.ds('commit send box:0:0', 'commit', f's={sid}&op={op}')
    for w in ('party:0', 'box:0:1', 'box:0:5', 'box:0:6', 'box:3:7', 'box:9:9', 'box:24:0', 'boat:1', 'party', 'box:0'):
        a = r.ds(f'prepare send {w}', 'prepare', f's={sid}&kind=send&where={w}')
        if first(a).startswith('OK'):
            r.ds(f'abort send {w}', 'abort', 'op=' + first(a).split('\t')[1])
    r.ds('prepare, unknown kind', 'prepare', f's={sid}&kind=juggle')
    # ---- the watch syncs: both arrive
    team = [{'slot': 0, 'species': 25, 'name': 'Sparky', 'level': 18, 'shiny': False, 'isEgg': False, 'fromSave': True},
            {'slot': 1, 'species': 133, 'name': 'Évoli', 'level': 30, 'shiny': True, 'isEgg': False, 'fromSave': False},
            {'slot': 2, 'species': 0, 'name': '', 'level': 1, 'shiny': False, 'isEgg': True, 'fromSave': False},
            'not a pet']
    a = r.watch('sync (two waiting)', 'sync', {'team': team, 'have': []})
    outbox = json.loads(a[2])['outbox']
    ids = [o['id'] for o in outbox]
    # cancel the second before the watch takes it
    a = r.ds('prepare cancel', 'prepare', f's={sid}&kind=cancel&id={ids[1]}')
    op_c, save_c = apply(save, a[2])
    r.ds('prepare cancel again (held)', 'prepare', f's={sid}&kind=cancel&id={ids[1]}')
    r.watch('sync while it is held', 'sync', {'team': team, 'have': []})
    r.ds('link shows it held', 'link', f's={sid}')
    save = save_c
    r.ds('commit cancel', 'commit', f's={sid}&op={op_c}')
    r.ds('cancel what already went', 'prepare', f's={sid}&kind=cancel&id=nope')
    r.watch('sync: the first arrived', 'sync', {'team': team, 'have': [ids[0]]})
    r.watch('ack', 'ack', {'ids': [ids[0]], 'team': team[:2]})
    # ---- recalls
    r.ds('recall slot 1', 'recall', f's={sid}&slot=1')
    r.ds('recall the egg', 'recall', f's={sid}&slot=2')
    r.ds('recall an empty slot', 'recall', f's={sid}&slot=5')
    r.ds('recall, not a number', 'recall', f's={sid}&slot=x')
    r.watch('sync keeps the recall', 'sync', {'team': team, 'have': []})
    r.ds('cancel the recall', 'recall', f's={sid}&slot=1&cancel=1')
    r.ds('recall slot 0', 'recall', f's={sid}&slot=0')
    # ---- the watch sends Pokémon back
    raw = outbox[0]['raw']
    r.watch('deposit from the save, evolved and grown', 'deposit',
            {'id': 'dep-1', 'slot': 0, 'species': 26, 'level': 30, 'shiny': False, 'nick': 'Sparky♀', 'genes': [120, 100, 80],
             'bond': 40, 'raw': raw})
    r.watch('deposit again (a retry)', 'deposit', {'id': 'dep-1', 'species': 26})
    r.watch('deposit raised on the watch, shiny', 'deposit',
            {'id': 'dep-2', 'slot': 1, 'species': 133, 'level': 31, 'shiny': True, 'nick': 'Évoli', 'genes': [140, 95, 60],
             'bond': 200})
    r.watch('deposit caught', 'deposit',
            {'id': 'dep-3', 'slot': 3, 'species': 4, 'level': 12, 'shiny': False, 'caught': True, 'ball': 2})
    r.watch('deposit caught, no ball', 'deposit', {'id': 'dep-4', 'slot': 4, 'species': 700, 'level': 50, 'caught': True})
    r.watch('deposit, missing id', 'deposit', {'species': 4})
    r.watch('deposit, missing species', 'deposit', {'id': 'dep-5'})
    r.watch('deposit, damaged raw', 'deposit', {'id': 'dep-6', 'species': 4, 'raw': base64.b64encode(b'x' * 136).decode()})
    r.watch('deposit, short raw', 'deposit', {'id': 'dep-7', 'species': 4, 'raw': 'AAAA'})
    r.watch('deposit, unknown species', 'deposit', {'id': 'dep-8', 'species': 1024, 'level': 5})
    r.watch('deposit, numeric id', 'deposit', {'id': 77, 'species': 25, 'level': 9, 'nick': '  Zap  '})
    r.ds('link with the inbox', 'link', f's={sid}')
    # ---- put one away, abort one, then the rest
    a = r.ds('prepare deposit dep-2 to box 5', 'prepare', f's={sid}&kind=deposit&id=dep-2&box=5')
    op, save = apply(save, a[2])
    r.ds('commit deposit dep-2', 'commit', f's={sid}&op={op}')
    a = r.ds('prepare deposit dep-3', 'prepare', f's={sid}&kind=deposit&id=dep-3')
    r.ds('prepare deposit dep-3 again (held)', 'prepare', f's={sid}&kind=deposit&id=dep-3')
    r.ds('abort it', 'abort', 'op=' + first(a).split('\t')[1])
    r.ds('deposit all: #1024 blocks it', 'prepare', f's={sid}&kind=deposit&all=1')
    a = r.ds('prepare deposit dep-1', 'prepare', f's={sid}&kind=deposit&id=dep-1')
    op, save_all = apply(save, a[2])
    # the DSi writes it, then the commit is lost: it reconnects with the new file
    save = save_all
    a = r.ds('open after a lost commit (settles it)', 'open', f'name=Boundless.sav', save)
    sid = first(a).split('\t')[1]
    for i in ('dep-1', 'dep-4', '77', 'dep-8'):
        a = r.ds(f'deposit {i}', 'prepare', f's={sid}&kind=deposit&id={i}')
        if first(a).startswith('OK'):
            op, save = apply(save, a[2])
            r.ds(f'commit deposit {i}', 'commit', f's={sid}&op={op}')
    # a journaled change settled on reconnect
    a = r.ds('prepare send box:1:0', 'prepare', f's={sid}&kind=send&where=box:1:0')
    op, save2 = apply(save, a[2])
    r.ds('settle it, written', 'settle', f'op={op}&written=1')
    save = save2
    r.ds('commit after settling', 'commit', f's={sid}&op={op}')
    a = r.ds('open the written save', 'open', f'name=Boundless.sav&op={op}&written=1', save)
    sid = first(a).split('\t')[1]
    a = r.ds('prepare send box:1:29', 'prepare', f's={sid}&kind=send&where=box:1:29')
    op = first(a).split('\t')[1]
    r.ds('settle it, not written', 'settle', f'op={op}&written=0')
    r.ds('settle with no op (drops all)', 'settle', 'written=1')
    # ---- a party of one; full boxes; session limit
    lone = open(os.path.join(FX, 'lone.sav'), 'rb').read()
    a = r.ds('open a save with one Pokémon', 'open', 'name=lone.sav', lone)
    sid2 = first(a).split('\t')[1]
    r.ds('send the last one', 'prepare', f's={sid2}&kind=send&where=party:1')
    full = open(os.path.join(FX, 'full.sav'), 'rb').read()
    a = r.ds('open full boxes', 'open', 'name=full.sav', full)
    sid3 = first(a).split('\t')[1]
    r.watch('deposit one more', 'deposit', {'id': 'dep-9', 'species': 1, 'level': 5})
    r.watch('deposit another', 'deposit', {'id': 'dep-10', 'species': 2, 'level': 5})
    a = r.ds('deposit into the last free slot', 'prepare', f's={sid3}&kind=deposit&id=dep-9')
    full2 = apply(full, a[2])[1]
    r.ds('commit it', 'commit', f's={sid3}&op={first(a).split(chr(9))[1]}')
    r.ds('boxes full', 'prepare', f's={sid3}&kind=deposit&id=dep-10')
    r.ds('the first session was evicted', 'link', f's={sid}')
    r.ds('prepare in an evicted session', 'prepare', f's={sid}&kind=send&where=party:0')
    r.ds('prepare in the lone session', 'prepare', f's={sid2}&kind=send&where=party:0')
    # ---- the Pokédex, maps and art
    r.ds('dex list', 'dex')
    for k in ('1-0', '25-0', '26-1', '669-0', '999-0'):
        r.ds(f'dex {k}', 'dex', f'k={k}')
    for reg in ('U', 'J', 'X'):
        r.ds(f'map {reg}', 'map', f'r={reg}')
    for q in ('n=1', 'n=1&shiny=1', 'n=2', 'n=25', 'n=0', 'n=2000', 'n=x'):
        r.ds(f'portrait {q}', 'portrait', q)
        if q != 'n=1&shiny=1':
            r.ds(f'sprite {q}', 'sprite', q)
    r.rust_only('sprite never fetched: try again later', 503, 'sprite', 'n=1&shiny=1')
    r.rust_only('portrait never fetched: try again later', 503, 'portrait', 'n=4')
    r.watch('watch dex (none yet)', 'dex', {'have': None})
    r.watch('watch dex (has it)', 'dex', {'have': 1797309004})
    r.watch('watch dex (has an older one)', 'dex', {'have': 1})
    r.ds('hello at the end', 'hello')


def main():
    tmp = tempfile.mkdtemp(prefix='tp-replay-')
    py_data, rs_data, pack = (os.path.join(tmp, x) for x in ('py', 'rs', 'pack'))
    for d in (py_data, rs_data):
        os.makedirs(d)
        open(os.path.join(d, 'watch-token'), 'w').write(WT)
        open(os.path.join(d, 'ds-token'), 'w').write(DT)
    # a state from before: log lines and a watch sync of some time ago
    before = {'outbox': [], 'inbox': [], 'recalls': [], 'deposited': ['old-1'],
              'watch': {'team': [{'slot': 0, 'species': 7, 'name': 'Squirt', 'level': 9, 'shiny': False, 'isEgg': False,
                                  'fromSave': False, 'speciesName': 'Squirtle'}], 'at': NOW - 4000.75},
              'log': [{'at': NOW - 59.9, 'text': 'Café — the start…'}, {'at': NOW - 86400 * 3 - 0.5, 'text': 'older'}]}
    for d in (py_data, rs_data):
        json.dump(before, open(os.path.join(d, 'state.json'), 'w'), ensure_ascii=False)
    os.makedirs(os.path.join(py_data, 'cache'))
    shutil.copy(os.path.join(FX, 'romdata-test.json'), os.path.join(py_data, 'cache', 'romdata-test.json'))
    subprocess.run([sys.executable, os.path.join(HERE, 'make_pack.py'), py_data, pack], check=True)
    host = os.path.join(ESP32, 'target', 'release', 'tamapoke-link-host')
    procs = [
        subprocess.Popen([sys.executable, os.path.join(HERE, 'py_server.py'), str(PY_PORT), py_data, str(SEED), str(NOW), DATE],
                         stdout=subprocess.PIPE, stderr=open(os.path.join(tmp, 'py.log'), 'w')),
        subprocess.Popen([host, 'serve', '--data', rs_data, '--pack', pack, '--port', str(RS_PORT), '--sessions', '2',
                          '--wording', 'mac', '--fake-time', str(NOW), '--date', DATE, '--seed', str(SEED)],
                         stdout=subprocess.DEVNULL, stderr=open(os.path.join(tmp, 'rs.log'), 'w')),
    ]
    try:
        procs[0].stdout.readline()
        for _ in range(100):
            try:
                socket.create_connection(('127.0.0.1', RS_PORT), timeout=1).close()
                break
            except OSError:
                time.sleep(0.1)
        r = Replay()
        script(r)
    finally:
        for p in procs:
            p.terminate()
    print(f'\n{r.checks} requests: {len(r.diffs)} different, {len(r.py_crashes)} where link/server.py crashed. '
          f'Logs in {tmp}')
    sys.exit(1 if r.diffs else 0)


if __name__ == '__main__':
    main()
