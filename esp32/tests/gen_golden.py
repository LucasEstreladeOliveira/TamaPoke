"""Golden values from link/gen5.py, link/savefile.py and link/server.py for the
core's unit tests (esp32/core/tests/golden.rs). Run after fixtures.py.

  python3 esp32/tests/gen_golden.py      # writes esp32/tests/fixtures/golden.json and national.json
"""
import hashlib
import json
import os
import random
import struct
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(os.path.dirname(HERE))
FX = os.path.join(HERE, 'fixtures')
os.environ['TAMAPOKE_LINK_DATA'] = tempfile.mkdtemp(prefix='tp-golden-')
sys.path.insert(0, os.path.join(REPO, 'link'))
sys.path.insert(0, os.path.join(REPO, 'tools'))
import gen5  # noqa: E402
import savefile  # noqa: E402
import server  # noqa: E402
import esp32_pack  # noqa: E402

rnd = random.Random(31337)
t_json = json.load(open(os.path.join(FX, 'romdata-test.json'), encoding='utf-8'))
T = server.Tables(t_json)
save = open(os.path.join(FX, 'test.sav'), 'rb').read()
g = {}

g['crc16'] = [[b.hex(), savefile.crc16(b)] for b in (b'', b'123456789', bytes(rnd.randrange(256) for _ in range(1000)))]
g['exp'] = [[gen5.exp_for_level(gr, n) for n in range(1, 101)] for gr in range(6)]
g['levelForExp'] = [[gr, e, gen5.level_for_exp(gr, e)] for gr in range(6) for e in (0, 1, 7, 99, 1000, 5000, 125000, 640000, 2000000)]
g['stats'] = []
for _ in range(300):
    base = [rnd.choice([1, rnd.randrange(1, 256)]) for _ in range(6)]
    ivs, evs = [rnd.randrange(32) for _ in range(6)], [rnd.randrange(256) for _ in range(6)]
    lv, nat = rnd.randrange(1, 101), rnd.randrange(25)
    g['stats'].append([base, ivs, evs, lv, nat, gen5.calc_stats(base, ivs, evs, lv, nat), gen5.nature_effect(nat)])
g['text'] = [[s, gen5.write_text(s, 11, True).hex(), gen5.write_text(s, 8).hex()] for s in ('Rosé', 'Sparky♀', 'A♂B', 'LongNameHereOK', '')]

sv = savefile.Save(data=save)
g['hashes'] = {'native': sv.native_hash().hex(), 'ext': sv._ext_hash(sv._ext_slot()).hex(), 'slot': sv._ext_slot()}
g['trainer'] = sv.trainer()
g['boxNames'] = sv.box_names()
mons = []
spots = [('party', i) for i in range(sv.party_count())] + [('box', b, s) for b in range(24) for s in range(30)]
for w in spots:
    plain = sv.get(w)
    if plain is None:
        continue
    raw = sv.party_raw(w[1]) if w[0] == 'party' else sv.box_raw(w[1], w[2])
    p = gen5.parse(plain)
    d = server.describe(plain, T)
    d.pop('where')
    mons.append({'where': list(w), 'raw': raw.hex(), 'plain': plain.hex(), 'encrypted': gen5.encrypt(plain).hex(),
                 'parse': p, 'describe': d, 'visitor': server.visitor_payload(plain, T, 'vid')})
g['mons'] = mons
g['emptyBox'] = gen5.empty_box_slot().hex()
g['emptyParty'] = gen5.empty_party_slot().hex()


def corrupt(off, label):
    d = bytearray(save)
    d[off] ^= 0x01
    try:
        savefile.Save(data=bytes(d))
        return [label, off, None]
    except savefile.SaveError as e:
        return [label, off, str(e)]


g['validate'] = [corrupt(0x500, 'block 1'), corrupt(0x18E10, 'party block'), corrupt(savefile.TABLE_OFF + 4, 'table entry'),
                 corrupt(savefile.TABLE_CHK, 'table crc'), corrupt(savefile.MIRROR_OFF + 0x500, 'mirror'),
                 corrupt(0x80000 + 0x40, 'seal native'), corrupt(0x80000 + 0x60, 'seal ext'),
                 corrupt(0x80000 + 0x14, 'seal counter'), corrupt(0x80000 + 0x100, 'seal payload'),
                 corrupt(0xF0000, 'outside the game data')]
try:
    savefile.Save(data=save[:0xF0000])
except savefile.SaveError as e:
    g['tooSmall'] = str(e)


def op(fn):
    s = savefile.Save(data=save)
    try:
        out = fn(s)
        return {'ok': hashlib.sha256(s.sealed()).hexdigest(), 'out': out if not isinstance(out, bytes) else out.hex()}
    except savefile.SaveError as e:
        return {'err': str(e)}


box00 = sv.get(('box', 0, 0))
g['ops'] = {
    'take_party 0': op(lambda s: s.take_party(0)),
    'take_party 3': op(lambda s: s.take_party(3)),
    'take_party 9': op(lambda s: s.take_party(9)),
    'take_box 0 0': op(lambda s: s.take_box(0, 0)),
    'take_box 0 1': op(lambda s: s.take_box(0, 1)),
    'take_box 24 0': op(lambda s: s.take_box(24, 0)),
    'put_box 3 4': op(lambda s: s.put_box(box00, 3, 4)),
    'put_box 0 0': op(lambda s: s.put_box(box00, 0, 0)),
    'first_empty': op(lambda s: list(s.first_empty())),
    'first_empty 5': op(lambda s: list(s.first_empty(5))),
    'first_empty -1': op(lambda s: list(s.first_empty(-1))),
}
lone = savefile.Save(data=open(os.path.join(FX, 'lone.sav'), 'rb').read())
try:
    lone.take_party(1)
except savefile.SaveError as e:
    g['loneTake'] = str(e)
full = savefile.Save(data=open(os.path.join(FX, 'full.sav'), 'rb').read())
g['fullFirstEmpty'] = list(full.first_empty(3))

trainer = sv.trainer()
fw = []
p0 = sv.get(('party', 0))
raw0 = __import__('base64').b64encode(p0).decode()
for pkg in ({'species': 25, 'level': 18, 'raw': raw0},
            {'species': 25, 'level': 40, 'raw': raw0, 'nick': 'Bolt'},
            {'species': 26, 'level': 30, 'raw': raw0},
            {'species': 26, 'level': 5, 'raw': raw0, 'nick': 'Raichu'},
            {'species': 700, 'level': 60, 'raw': raw0, 'nick': 'Sparky♀'}):
    fw.append([pkg, server.from_watch(pkg, T, trainer).hex()])
g['fromWatchRaw'] = fw
g['dsText'] = [[s, server.ds_text(s)] for s in ('Café', 'Évoli ♀', 'a\t\tb\nc', 'Flabébé – ’x’…', '♂♀·—', 'ﬁ ½ ² Ⅻ 𝐀', '日本', 'İıŁø')]
g['patches'] = []
a = bytearray(save)
b = bytearray(save)
for off, n in ((10, 3), (40, 1), (600, 20), (5000, 600), (0x80000, 32), (len(b) - 2, 2)):
    for k in range(n):
        b[off + k] ^= 0x5A
g['patches'] = [[off, d.hex()] for off, d in server.ds_patches(bytes(a), bytes(b))]
g['patchedSha'] = hashlib.sha256(bytes(b)).hexdigest()

json.dump(g, open(os.path.join(FX, 'golden.json'), 'w'), ensure_ascii=False)
json.dump(esp32_pack.national_json(server), open(os.path.join(FX, 'national.json'), 'w'), ensure_ascii=False)
print('golden:', {k: (len(v) if isinstance(v, (list, dict)) else 1) for k, v in g.items()})
