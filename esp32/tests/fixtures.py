"""Synthetic test data for the ESP32 link: a valid 1 MB Boundless Black 2 save
and game tables, built with link/savefile.py and link/gen5.py (no real save or
ROM involved). Deterministic: running it again writes the same bytes.

  python3 esp32/tests/fixtures.py            # writes esp32/tests/fixtures/
"""
import json
import os
import random
import struct
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(os.path.dirname(HERE))
sys.path.insert(0, os.path.join(REPO, 'link'))
import gen5  # noqa: E402
import savefile  # noqa: E402

OUT = os.path.join(HERE, 'fixtures')
SAVE_SIZE = 1 << 20
COUNTER = 7
EXT_LEN = 0x240          # length of the B2DEXEXT payload covered by the header hash

NATURES = ['Hardy', 'Lonely', 'Brave', 'Adamant', 'Naughty', 'Bold', 'Docile', 'Relaxed', 'Impish', 'Lax',
           'Timid', 'Hasty', 'Serious', 'Jolly', 'Naive', 'Modest', 'Mild', 'Quiet', 'Bashful', 'Rash',
           'Calm', 'Gentle', 'Sassy', 'Careful', 'Quirky']


def tables():
    """Game tables in the romdata cache format (version 2), made up but shaped
    like the real ones: forms, abilities above 255, a national mapping that
    isn't the identity past 649, moves outside the PP table."""
    rnd = random.Random(1234)
    n_species = 700
    species = ['-----'] + [f'Mon{i}' for i in range(1, n_species)]
    to_nat = {str(i): i for i in range(1, 650)}
    to_nat.update({'650': 700, '651': 808, '652': 906, '653': 25})   # 653 -> 25 too: the later one wins
    personal = []
    for i in range(n_species):
        if i == 0:
            personal.append({'base': [0] * 6, 'gender': 255, 'friendship': 0, 'growth': 0,
                             'abilities': [0, 0, 0], 'formIndex': 0, 'forms': 0})
            continue
        ab = [rnd.randrange(1, 250), rnd.choice([0, rnd.randrange(1, 250)]), rnd.choice([0, rnd.randrange(1, 250)])]
        if i % 17 == 0:
            ab[0] = 256 + rnd.randrange(1, 140)      # the hack's abilities above 255
        if i % 23 == 0:
            ab = [300, 310, 320]                       # none fit a byte
        personal.append({'base': [rnd.randrange(1, 160) for _ in range(6)],
                         'gender': rnd.choice([0, 31, 63, 127, 191, 254, 255]),
                         'friendship': rnd.choice([35, 50, 70, 90]), 'growth': rnd.randrange(6),
                         'abilities': ab, 'formIndex': 0, 'forms': 1})
    personal[292]['base'][0] = 1                       # a Shedinja
    for sp, idx, forms in ((3, 680, 2), (6, 682, 3)):  # species with forms: alternate entries
        personal[sp]['forms'], personal[sp]['formIndex'] = forms, idx
    learnsets = []
    for i in range(n_species):
        ls = sorted([[rnd.randrange(1, 560), rnd.randrange(1, 70)] for _ in range(rnd.randrange(2, 12))],
                    key=lambda x: x[1])
        if i % 11 == 0 and ls:
            ls.append(list(ls[0]))                     # a repeat
        if i % 13 == 0:
            ls.insert(0, [0, 1])                       # a blank move
        if i % 19 == 0:
            ls.append([600, 2])                        # past the move tables
        learnsets.append(ls)
    learnsets[5] = []                                  # knows nothing: the default move
    moves = ['---'] + [f'Move {i}' for i in range(1, 560)]
    return {
        'version': 2, 'gameCode': 'TEST',
        'species': species, 'toNational': to_nat, 'personal': personal, 'learnsets': learnsets,
        'moves': moves, 'movePP': [0] + [rnd.choice([5, 10, 15, 20, 25, 30, 35, 40]) for _ in range(559)],
        'moveType': [0] + [rnd.randrange(18) for _ in range(559)],
        'abilities': ['-'] + [f'Ability {i}' for i in range(1, 300)],
        'items': ['None'] + [f'Item {i}' for i in range(1, 100)],
        'natures': NATURES,
    }


def mon(t, rnd, species, level, *, nick=None, egg=False, shiny=False, form=0, ot='Rosé', tid=1234, sid=5678,
        hidden=False, item=0, female=None):
    per = t['personal'][species]
    pid = rnd.getrandbits(32)
    if shiny:
        low = pid & 0xFFFF
        pid = (((tid ^ sid ^ low) & 0xFFFF) << 16) | low
    moves = [m for m, lv in t['learnsets'][species] if lv <= level and m][-4:] or [33]
    plain = gen5.build(
        pid=pid, species=species, name=nick or t['species'][species],
        level_exp=gen5.exp_for_level(per['growth'], level) + rnd.randrange(3),
        tid=tid, sid=sid, ot=ot, ot_female=True, language=2, origin=23,
        ivs=[rnd.randrange(32) for _ in range(6)], nature=rnd.randrange(25), ability=per['abilities'][0] & 0xFF,
        hidden=hidden, friendship=per['friendship'], moves=moves,
        pps=[(t['movePP'][m] if m < len(t['movePP']) else 10) for m in moves],
        female=bool(rnd.getrandbits(1)) if female is None else female, genderless=per['gender'] == 255,
        met_level=level, met_place=4, met_date=(24, 5, 17))
    p = bytearray(plain)
    struct.pack_into('<H', p, 0x0A, item)
    p[0x18:0x1E] = bytes(rnd.randrange(0, 253) for _ in range(6))     # EVs
    p[0x34:0x38] = bytes(rnd.randrange(4) for _ in range(4))          # PP ups
    p[0x40] = (p[0x40] & 0x07) | ((form & 0x1F) << 3)
    iv, = struct.unpack_from('<I', p, 0x38)
    if egg:
        iv |= 1 << 30
    struct.pack_into('<I', p, 0x38, iv)
    plain = bytes(p)
    if nick:
        plain = gen5.set_nickname(plain, nick)
    return gen5.encrypt(plain)   # fixes the checksum


def save(t, *, full=False, lone=False):
    """A valid save. full: every box slot taken but box 24's last one.
    lone: one Pokémon in the party (it can't leave)."""
    rnd = random.Random(99)
    d = bytearray(SAVE_SIZE)
    # box names: a few set, the rest left blank ("BOX n")
    for i, name in ((0, 'Café'), (1, 'Friends ♀'), (5, 'Keep')):
        d[4 + 0x28 * i:4 + 0x28 * i + 0x14] = gen5.write_text(name, 10)
    # trainer
    tr = savefile.TRAINER_OFF
    d[tr + 4:tr + 0x14] = gen5.write_text('Rosé', 8)
    struct.pack_into('<HH', d, tr + 0x14, 1234, 5678)
    d[tr + 0x1E], d[tr + 0x1F], d[tr + 0x21] = 2, 23, 1
    # party
    party = [mon(t, rnd, 25, 18, nick='Sparky♀'), mon(t, rnd, 4, 1, egg=True), mon(t, rnd, 7, 22, shiny=True),
             mon(t, rnd, 3, 30, form=1, item=12), mon(t, rnd, 292, 40)]
    if lone:
        party = [party[1], party[0]]   # an egg and one Pokémon
    base = savefile.PARTY_OFF + 8
    for i, raw in enumerate(party):
        d[base + i * gen5.PARTY_SIZE:base + i * gen5.PARTY_SIZE + gen5.SIZE] = raw
    for i in range(len(party), 6):
        d[base + i * gen5.PARTY_SIZE:base + (i + 1) * gen5.PARTY_SIZE] = gen5.empty_party_slot()
    struct.pack_into('<I', d, savefile.PARTY_OFF + 4, len(party))
    # boxes
    def put(b, s, raw):
        off = savefile.BOX_OFF + b * savefile.BOX_STRIDE + s * gen5.SIZE
        d[off:off + gen5.SIZE] = raw
    put(0, 0, mon(t, rnd, 1, 12))
    put(0, 1, gen5.empty_box_slot())
    put(0, 2, mon(t, rnd, 650, 35, hidden=True))                      # national 700
    put(0, 3, mon(t, rnd, 6, 41, form=2, nick='Blaze'))
    put(0, 5, mon(t, rnd, 34, 55, shiny=True, item=55))               # an ability above 255
    put(0, 6, mon(t, rnd, 46, 70))                                    # no ability fits a byte
    put(1, 0, mon(t, rnd, 133, 25, nick='Évoli'))
    put(1, 29, mon(t, rnd, 5, 9))                                     # knows nothing
    put(3, 7, mon(t, rnd, 400, 100))
    put(23, 29, mon(t, rnd, 150, 70))
    if full:
        for b in range(savefile.BOXES):
            for s in range(savefile.BOX_SLOTS):
                off = savefile.BOX_OFF + b * savefile.BOX_STRIDE + s * gen5.SIZE
                if not any(d[off:off + gen5.SIZE]) and (b, s) != (23, 28):
                    put(b, s, mon(t, rnd, rnd.randrange(1, 649), rnd.randrange(1, 90)))
    # checksums, counter, seal
    sv = savefile.Save.__new__(savefile.Save)
    sv.path, sv.data = None, d
    for i, size, off in savefile.BLOCKS:
        sv._fix_block(off, size, i)
    struct.pack_into('<I', d, 0x362B4, COUNTER)
    struct.pack_into('<H', d, savefile.TABLE_CHK, savefile.crc16(d[savefile.TABLE_OFF:savefile.TABLE_OFF + savefile.TABLE_LEN]))
    for k, slot in enumerate(savefile.EXT_SLOTS):
        d[slot:slot + 8] = b'B2DEXEXT'
        struct.pack_into('<I', d, slot + 0xC, EXT_LEN)
        struct.pack_into('<I', d, slot + 0x14, COUNTER if k == 0 else COUNTER - 1)   # the other slot is older
        d[slot + 0x80:slot + 0x80 + EXT_LEN] = bytes(rnd.randrange(256) for _ in range(EXT_LEN))
    sv._seal()
    sv.validate()
    return bytes(d)


def dex():
    """A small Pokédex in dex.load()'s shape: forms, evolution links, places the
    map knows and ones it doesn't, text that needs ds_text."""
    types = ['Normal', 'Fighting', 'Flying', 'Poison', 'Ground', 'Rock', 'Bug', 'Ghost', 'Steel', 'Fire', 'Water',
             'Grass', 'Electric', 'Psychic', 'Ice', 'Dragon', 'Dark', 'Fairy']
    mons = []
    for n, name, t in ((1, 'Bulbasaur', [11, 3]), (2, 'Ivysaur', [11, 3]), (3, 'Venusaur', [11, 3]),
                       (25, 'Pikachu', [12]), (26, 'Raichu', [12]), (133, 'Eevee', [0]), (134, 'Vaporeon', [10]),
                       (135, 'Jolteon', [12]), (669, 'Flabébé', [17])):
        mons.append({'k': f'{n}-0', 'n': name, 'd': n, 't': t, 's': [45 + n % 50, 49, 49, 65, 65, 45],
                     'a': ['Overgrow', 'Static'][:1 + n % 2], 'h': 'Chlorophyll' if n % 3 else ''})
    mons.append({'k': '26-1', 'n': 'Raichu (Alola)', 'd': 26, 't': [12, 13], 's': [60, 85, 50, 95, 85, 110],
                 'a': ['Surge Surfer'], 'h': ''})
    edges = [['1-0', '2-0', 'Lv 16'], ['2-0', '3-0', 'Lv 32'], ['25-0', '26-0', 'Thunder Stone'],
             ['25-0', '26-1', 'Thunder Stone – in Alola'], ['133-0', '134-0', 'Water Stone'],
             ['133-0', '135-0', 'Thunder Stone']]
    where = {
        '1-0': [{'place': 'Route 1', 'detail': 'Grass 10%, Lv 2–4', 'phase': 'Story', 'kind': 'wild'},
                {'place': 'Route 1', 'detail': 'Grass 10%, Lv 2–4', 'phase': 'Story', 'kind': 'wild'},
                {'place': 'Aspertia City', 'detail': 'Gift', 'kind': 'gift', 'note': 'From the professor’s aide'}],
        '25-0': [{'place': 'Nowhere Special', 'detail': 'Surfing 60%, Lv 36–41', 'phase': 'Post-game', 'kind': 'wild'}],
        '669-0': [{'place': 'Route 29', 'detail': 'Grass · morning', 'phase': 'Johto', 'kind': 'wild'}],
    }
    return {'version': 1, 'source': 'https://example.invalid/docs/', 'types': types, 'mons': mons,
            'edges': edges, 'where': where, 'fetched': 1797309004.449478}


def art():
    """Portraits and sprites in the DSi's formats (made up), by key: "0001" / "0001s".
    0002 has none (SpriteCollab has nothing); 0004 is missing (never fetched)."""
    rnd = random.Random(5)
    portrait = lambda: bytes(rnd.randrange(256) for _ in range(28 * 28 * 2)) + bytes(40 * 40 * 2)
    sprite = lambda w, h, n: bytes([ord('S'), w, h, n] + [8] * n) + (b'\0' if (4 + n) % 2 else b'') + \
        bytes(rnd.randrange(4) for _ in range(w * h * 2 * n))
    return ({'0001': portrait(), '0001s': portrait(), '0002': b'', '0025': portrait()},
            {'0001': sprite(24, 20, 3), '0002': b'', '0025': sprite(32, 32, 4)})


def main():
    os.makedirs(OUT, exist_ok=True)
    with open(os.path.join(OUT, 'dex.json'), 'w', encoding='utf-8') as f:
        json.dump(dex(), f, ensure_ascii=False)
    t = tables()
    with open(os.path.join(OUT, 'romdata-test.json'), 'w', encoding='utf-8') as f:
        json.dump(t, f, ensure_ascii=False, separators=(',', ':'))
    for name, kw in (('test.sav', {}), ('full.sav', {'full': True}), ('lone.sav', {'lone': True})):
        with open(os.path.join(OUT, name), 'wb') as f:
            f.write(save(t, **kw))
    print('wrote', OUT)


if __name__ == '__main__':
    main()
