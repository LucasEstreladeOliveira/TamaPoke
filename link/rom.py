"""Read the game tables TamaPoke Link needs from a Pokémon Black 2 ROM hack
(made for Pokémon Boundless Black 2, which keeps Black 2's file layout but
expands the species, move and ability lists).

Everything comes from the user's own ROM: species names (and from them the
mapping between the hack's species numbers and the national dex), base stats,
growth rates, abilities, learnsets, move/ability/item/nature names, move PP and types.
The result is cached as JSON next to the rest of the link's data, so the ROM
is only needed the first time.
"""
import hashlib
import json
import os
import re
import struct

# Black 2 / White 2 archive paths
SYSTEM_TEXT = 'a/0/0/2'
PERSONAL = 'a/0/1/6'
LEARNSETS = 'a/0/1/8'
MOVE_DATA = 'a/0/2/1'
TXT_SPECIES, TXT_ABILITIES, TXT_MOVES, TXT_ITEMS, TXT_NATURES = 90, 374, 403, 64, 27

CACHE_VERSION = 2


class NDS:
    """Just enough of the DS cartridge format to read files by path."""

    def __init__(self, path):
        self.f = open(path, 'rb')
        h = self._read(0, 0x200)
        self.code = h[0xC:0x10].decode('latin1')
        fnt_off, fnt_len, fat_off, fat_len = struct.unpack_from('<IIII', h, 0x40)
        self.fnt = self._read(fnt_off, fnt_len)
        self.fat = self._read(fat_off, fat_len)
        self.paths = {}
        self._walk(0xF000, '')

    def close(self):
        self.f.close()

    def _read(self, off, n):
        self.f.seek(off)
        return self.f.read(n)

    def _walk(self, dir_id, prefix):
        off, first, _ = struct.unpack_from('<IHH', self.fnt, (dir_id & 0xFFF) * 8)
        fid = first
        while True:
            t = self.fnt[off]
            off += 1
            if t == 0:
                break
            name = self.fnt[off:off + (t & 0x7F)].decode('latin1')
            off += t & 0x7F
            if t & 0x80:
                sub = struct.unpack_from('<H', self.fnt, off)[0]
                off += 2
                self._walk(sub, prefix + name + '/')
            else:
                self.paths[prefix + name] = fid
                fid += 1

    def file(self, path):
        a, b = struct.unpack_from('<II', self.fat, self.paths[path] * 8)
        return self._read(a, b - a)


def narc(data):
    if data[:4] != b'NARC':
        raise ValueError('not a NARC archive')
    off = struct.unpack_from('<H', data, 0xC)[0]
    n = struct.unpack_from('<I', data, off + 8)[0]
    fat = [struct.unpack_from('<II', data, off + 12 + 8 * i) for i in range(n)]
    off += struct.unpack_from('<I', data, off + 4)[0]          # BTAF -> BTNF
    off += struct.unpack_from('<I', data, off + 4)[0]          # BTNF -> GMIF
    base = off + 8
    return [data[base + a:base + b] for a, b in fat]


# Gen 5 text uses a few private-use code points for symbols
TEXT_SPECIAL = {0x246D: '♂', 0x246E: '♀', 0x2467: '×', 0x2468: '÷', 0x2469: '…'}


def gen5_text(data):
    """A Gen 5 message file -> its strings (first language block)."""
    _, nentries, _, _, so = struct.unpack_from('<HHIII', data, 0)
    out = []
    for i in range(nentries):
        off, ln, _ = struct.unpack_from('<IHH', data, so + 4 + i * 8)
        if ln == 0:
            out.append('')
            continue
        key = struct.unpack_from('<H', data, so + off + 2 * (ln - 1))[0] ^ 0xFFFF
        chars = []
        for k in range(ln - 1, -1, -1):
            c = struct.unpack_from('<H', data, so + off + 2 * k)[0]
            chars.append(c ^ key)
            key = ((key >> 3) | (key << 13)) & 0xFFFF
        chars.reverse()
        s = ''
        for c in chars:
            if c == 0xFFFF:
                break
            if c in TEXT_SPECIAL:
                s += TEXT_SPECIAL[c]
            elif c == 0x246F:   # Nidoran's symbols in this hack's species list
                s += '♂'
            elif c < 0xE000:
                s += chr(c)
        out.append(s)
    return out


def _norm(s):
    s = s.lower().replace('é', 'e').replace('♀', 'f').replace('♂', 'm')
    return re.sub(r'[^a-z0-9]', '', s)


def _subseq(a, b):
    it = iter(b)
    return all(c in it for c in a)


def map_species(rom_names, national_names):
    """The hack's species index -> national dex number, matched by name.

    Names longer than 10 letters are abbreviated in the game ("Corvknight",
    "Fletchindr"), so those are matched as an in-order subsequence of a
    national name that isn't taken yet.
    """
    bynorm = {_norm(v): k for k, v in national_names.items()}
    m = {}
    for i, n in enumerate(rom_names):
        if i == 0 or not n:
            continue
        if n.startswith('Nidoran'):
            # 29 Nidoran♀ / 32 Nidoran♂ keep their national numbers
            m[i] = i if i in (29, 32) else None
            continue
        k = bynorm.get(_norm(n))
        if k is not None:
            m[i] = k
    m = {k: v for k, v in m.items() if v}
    used = set(m.values())
    for i, n in enumerate(rom_names):
        if i == 0 or i in m or len(n) < 10:
            continue
        nn = _norm(n)
        c = [d for d, v in national_names.items()
             if d not in used and _norm(v)[:1] == nn[:1] and _subseq(nn, _norm(v))]
        if len(c) == 1:
            m[i] = c[0]
            used.add(c[0])
    return m


def _personal(p):
    hi = p[0x35:0x38] if len(p) >= 0x38 else b'\0\0\0'
    abil = [p[0x18 + k] + (256 if hi[k] else 0) for k in range(3)]
    return {
        # stored HP, Atk, Def, Spe, SpA, SpD -> HP, Atk, Def, SpA, SpD, Spe
        'base': [p[0], p[1], p[2], p[4], p[5], p[3]],
        'gender': p[0x12],          # 0 male only .. 254 female only, 255 genderless
        'friendship': p[0x14],
        'growth': p[0x15],
        'abilities': abil,          # slot 1, slot 2, hidden
        'formIndex': struct.unpack_from('<H', p, 0x1C)[0],
        'forms': p[0x20],
    }


def _learnset(data):
    out = []
    for i in range(len(data) // 4):
        move, lv = struct.unpack_from('<HH', data, 4 * i)
        if move == 0xFFFF:
            break
        out.append([move, lv])
    return out


def rom_id(path):
    """A cheap fingerprint: size + header + file table (not the whole 512 MB)."""
    h = hashlib.sha1()
    with open(path, 'rb') as f:
        h.update(str(os.path.getsize(path)).encode())
        h.update(f.read(0x200))
        hdr = f.seek(0) or f.read(0x200)
        fat_off, fat_len = struct.unpack_from('<II', hdr, 0x48)
        f.seek(fat_off)
        h.update(f.read(fat_len))
    return h.hexdigest()[:16]


def extract(rom_path, national_names):
    r = NDS(rom_path)
    try:
        if not all(p in r.paths for p in (SYSTEM_TEXT, PERSONAL, LEARNSETS, MOVE_DATA)):
            raise ValueError('this ROM does not have the Black 2 / White 2 file layout')
        txt = narc(r.file(SYSTEM_TEXT))
        species = gen5_text(txt[TXT_SPECIES])
        personal = narc(r.file(PERSONAL))
        learn = narc(r.file(LEARNSETS))
        movedata = narc(r.file(MOVE_DATA))
        data = {
            'version': CACHE_VERSION,
            'gameCode': r.code,
            'species': species,
            'toNational': {str(k): v for k, v in map_species(species, national_names).items()},
            'personal': [_personal(p) if len(p) >= 0x21 else None for p in personal],
            'learnsets': [_learnset(x) for x in learn],
            'moves': gen5_text(txt[TXT_MOVES]),
            'movePP': [m[5] if len(m) > 5 else 0 for m in movedata],
            'moveType': [m[0] if m else -1 for m in movedata],   # 0 Normal ... 16 Dark, 17 Fairy
            'abilities': gen5_text(txt[TXT_ABILITIES]),
            'items': gen5_text(txt[TXT_ITEMS]),
            'natures': gen5_text(txt[TXT_NATURES])[:25],
        }
    finally:
        r.close()
    if len(data['toNational']) < 600:
        raise ValueError('could not read the species list from this ROM')
    return data


def load(rom_path, national_names, cache_dir):
    os.makedirs(cache_dir, exist_ok=True)
    cache = os.path.join(cache_dir, f'romdata-{rom_id(rom_path)}.json')
    if os.path.exists(cache):
        with open(cache, encoding='utf-8') as f:
            data = json.load(f)
        if data.get('version') == CACHE_VERSION and 'moveType' in data:
            return data
    data = extract(rom_path, national_names)   # new, or cached before move types were kept
    tmp = cache + '.tmp'
    with open(tmp, 'w', encoding='utf-8') as f:
        json.dump(data, f, ensure_ascii=False)
    os.replace(tmp, cache)
    return data


def load_cached(cache_dir):
    """The most recent cached ROM data (when the ROM isn't reachable)."""
    if not os.path.isdir(cache_dir):
        return None
    files = sorted((os.path.join(cache_dir, f) for f in os.listdir(cache_dir)
                    if f.startswith('romdata-') and f.endswith('.json')), key=os.path.getmtime)
    for path in reversed(files):
        with open(path, encoding='utf-8') as f:
            data = json.load(f)
        if data.get('version') == CACHE_VERSION:
            return data
    return None
