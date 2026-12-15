"""Gen 5 Pokémon records (PK5): decrypt, read, change and encrypt.

A boxed Pokémon is 136 bytes: an 8-byte header (PID, checksum) and four
32-byte blocks, shuffled by the PID and encrypted with the checksum. A party
Pokémon adds 84 bytes of battle stats, encrypted with the PID; the game
recomputes those whenever a Pokémon is boxed, so only the 136 bytes travel.

Layout (decrypted, unshuffled), the fields used here:
  0x00 PID  0x06 checksum  0x08 species  0x0A item  0x0C TID  0x0E SID
  0x10 EXP  0x14 friendship  0x15 ability  0x17 language  0x18 EVs x6
  0x28 moves x4  0x30 PP x4  0x34 PP ups x4  0x38 IVs (bit 30 egg, 31 nicknamed)
  0x40 fateful|gender|form  0x41 nature  0x42 hidden ability (bit 0)
  0x48 nickname (11 UTF-16)  0x5F origin game  0x68 OT name (8 UTF-16)
  0x78 egg date  0x7B met date  0x7E egg place  0x80 met place  0x83 ball
  0x84 met level | OT female (bit 7)
"""
import struct

SIZE = 136
PARTY_SIZE = 220

_ORDERS = ['ABCD', 'ABDC', 'ACBD', 'ACDB', 'ADBC', 'ADCB', 'BACD', 'BADC', 'BCAD', 'BCDA', 'BDAC', 'BDCA',
           'CABD', 'CADB', 'CBAD', 'CBDA', 'CDAB', 'CDBA', 'DABC', 'DACB', 'DBAC', 'DBCA', 'DCAB', 'DCBA']

# display order everywhere: HP, Atk, Def, SpA, SpD, Spe
STAT_NAMES = ['HP', 'Atk', 'Def', 'SpA', 'SpD', 'Spe']
# where each of those lives in the game's HP, Atk, Def, Spe, SpA, SpD order
_GAME_ORDER = [0, 1, 2, 4, 5, 3]


def _crypt(data, seed):
    out = bytearray(data)
    for i in range(0, len(data) - 1, 2):
        seed = (seed * 0x41C64E6D + 0x6073) & 0xFFFFFFFF
        struct.pack_into('<H', out, i, struct.unpack_from('<H', data, i)[0] ^ (seed >> 16))
    return bytes(out)


def checksum(plain):
    return sum(struct.unpack_from('<64H', plain, 8)) & 0xFFFF


def decrypt(raw):
    """Stored (encrypted, shuffled) bytes -> plain 136 bytes, checksum ok?"""
    raw = bytes(raw[:SIZE])
    pid, _, chk = struct.unpack_from('<IHH', raw, 0)
    body = _crypt(raw[8:SIZE], chk)
    order = _ORDERS[((pid & 0x3E000) >> 13) % 24]
    blocks = {order[i]: body[i * 32:(i + 1) * 32] for i in range(4)}
    plain = raw[:8] + b''.join(blocks[c] for c in 'ABCD')
    return plain, checksum(plain) == chk


def encrypt(plain):
    """Plain 136 bytes -> stored bytes (fixes the checksum)."""
    plain = bytearray(plain[:SIZE])
    struct.pack_into('<H', plain, 6, checksum(plain))
    pid, _, chk = struct.unpack_from('<IHH', plain, 0)
    order = _ORDERS[((pid & 0x3E000) >> 13) % 24]
    blocks = {c: bytes(plain[8 + 32 * i:8 + 32 * (i + 1)]) for i, c in enumerate('ABCD')}
    body = b''.join(blocks[c] for c in order)
    return bytes(plain[:8]) + _crypt(body, chk)


def is_empty(raw):
    """Empty slots hold an encrypted all-zero record (PID 0, checksum 0)."""
    if not any(raw[:SIZE]):
        return True
    plain, _ = decrypt(raw)
    return struct.unpack_from('<H', plain, 8)[0] == 0


def empty_box_slot():
    return encrypt(bytes(SIZE))


def empty_party_slot():
    return encrypt(bytes(SIZE)) + _crypt(bytes(PARTY_SIZE - SIZE), 0)


# ---- text -------------------------------------------------------------------

_TO_GAME = {'♂': 0x246D, '♀': 0x246E}
_FROM_GAME = {v: k for k, v in _TO_GAME.items()}


def read_text(b):
    s = ''
    for i in range(0, len(b) - 1, 2):
        c = struct.unpack_from('<H', b, i)[0]
        if c in (0xFFFF, 0):
            break
        s += _FROM_GAME.get(c, chr(c))
    return s


def write_text(s, chars, pad_end=False):
    """UTF-16 with a 0xFFFF terminator, padded with zeros. Nicknames also end
    the field with 0xFFFF (pad_end), the way the game writes them."""
    s = s[:chars - 1]
    out = bytearray(chars * 2)
    for i, ch in enumerate(s):
        struct.pack_into('<H', out, 2 * i, _TO_GAME.get(ch, ord(ch) & 0xFFFF))
    struct.pack_into('<H', out, 2 * len(s), 0xFFFF)
    if pad_end:
        struct.pack_into('<H', out, 2 * (chars - 1), 0xFFFF)
    return bytes(out)


# ---- growth and stats -------------------------------------------------------

def exp_for_level(growth, n):
    """Minimum EXP for level n (Gen 5 growth index: 0 medium fast, 1 erratic,
    2 fluctuating, 3 medium slow, 4 fast, 5 slow)."""
    if n <= 1:
        return 0
    n3 = n ** 3
    if growth == 1:
        if n <= 50:
            return n3 * (100 - n) // 50
        if n <= 68:
            return n3 * (150 - n) // 100
        if n <= 98:
            return n3 * ((1911 - 10 * n) // 3) // 500
        return n3 * (160 - n) // 100
    if growth == 2:
        if n <= 15:
            return n3 * ((n + 1) // 3 + 24) // 50
        if n <= 36:
            return n3 * (n + 14) // 50
        return n3 * (n // 2 + 32) // 50
    if growth == 3:
        return 6 * n3 // 5 - 15 * n * n + 100 * n - 140
    if growth == 4:
        return 4 * n3 // 5
    if growth == 5:
        return 5 * n3 // 4
    return n3


def level_for_exp(growth, exp):
    lv = 1
    while lv < 100 and exp >= exp_for_level(growth, lv + 1):
        lv += 1
    return lv


def calc_stats(base, ivs, evs, level, nature):
    """All in display order (HP, Atk, Def, SpA, SpD, Spe)."""
    up, down = nature // 5, nature % 5       # 0 Atk, 1 Def, 2 Spe, 3 SpA, 4 SpD
    mult = [1.0] * 6
    if up != down:
        mult[_GAME_ORDER.index(up + 1)] = 1.1
        mult[_GAME_ORDER.index(down + 1)] = 0.9
    out = []
    for i in range(6):
        core = (2 * base[i] + ivs[i] + evs[i] // 4) * level // 100
        if i == 0:
            out.append(1 if base[0] == 1 else core + level + 10)   # Shedinja
        else:
            out.append(int((core + 5) * mult[i]))
    return out


def nature_effect(nature):
    """(raised, lowered) as display-order stat indexes, or None for neutral."""
    up, down = nature // 5, nature % 5
    if up == down:
        return None
    return _GAME_ORDER.index(up + 1), _GAME_ORDER.index(down + 1)


# ---- reading ----------------------------------------------------------------

def parse(plain):
    """Plain 136 bytes -> dict of everything the link shows or changes."""
    pid, = struct.unpack_from('<I', plain, 0)
    species, item, tid, sid, exp = struct.unpack_from('<HHHHI', plain, 8)
    ivword, = struct.unpack_from('<I', plain, 0x38)
    evs_game = list(plain[0x18:0x1E])
    ivs_game = [(ivword >> (5 * k)) & 31 for k in range(6)]
    flags = plain[0x40]
    xor = tid ^ sid ^ (pid >> 16) ^ (pid & 0xFFFF)
    return {
        'pid': pid,
        'species': species,
        'item': item,
        'tid': tid,
        'sid': sid,
        'exp': exp,
        'friendship': plain[0x14],
        'ability': plain[0x15],
        'hiddenAbility': bool(plain[0x42] & 1),
        'evs': [evs_game[g] for g in _GAME_ORDER],
        'ivs': [ivs_game[g] for g in _GAME_ORDER],
        'moves': list(struct.unpack_from('<4H', plain, 0x28)),
        'pp': list(plain[0x30:0x34]),
        'ppUps': list(plain[0x34:0x38]),
        'egg': bool(ivword & (1 << 30)),
        'nicknamed': bool(ivword & (1 << 31)),
        'female': bool(flags & 2),
        'genderless': bool(flags & 4),
        'form': flags >> 3,
        'nature': plain[0x41],
        'nickname': read_text(plain[0x48:0x5E]),
        'ot': read_text(plain[0x68:0x78]),
        'otFemale': bool(plain[0x84] & 0x80),
        'ball': plain[0x83],
        'shiny': xor < 8,
    }


# ---- building ---------------------------------------------------------------

def set_species(plain, species, name, form=0):
    p = bytearray(plain)
    struct.pack_into('<H', p, 8, species)
    p[0x40] = (p[0x40] & 0x07) | ((form & 0x1F) << 3)
    ivword, = struct.unpack_from('<I', p, 0x38)
    if not ivword & (1 << 31):  # not nicknamed: the name follows the species
        p[0x48:0x5E] = write_text(name, 11, pad_end=True)
    return bytes(p)


def set_exp(plain, exp):
    p = bytearray(plain)
    struct.pack_into('<I', p, 0x10, exp)
    return bytes(p)


def set_ability(plain, ability):
    p = bytearray(plain)
    p[0x15] = ability & 0xFF
    return bytes(p)


def set_nickname(plain, name):
    p = bytearray(plain)
    p[0x48:0x5E] = write_text(name, 11, pad_end=True)
    ivword, = struct.unpack_from('<I', p, 0x38)
    struct.pack_into('<I', p, 0x38, ivword | (1 << 31))
    return bytes(p)


def build(*, pid, species, name, level_exp, tid, sid, ot, ot_female, language, origin,
          ivs, nature, ability, hidden, friendship, moves, pps, female, genderless,
          met_level, met_place, met_date, ball=4):
    """A new Pokémon, as the game would make one (ivs in display order)."""
    p = bytearray(SIZE)
    struct.pack_into('<I', p, 0, pid)
    struct.pack_into('<HHHHI', p, 8, species, 0, tid, sid, level_exp)
    p[0x14] = friendship
    p[0x15] = ability & 0xFF
    p[0x17] = language
    for k, m in enumerate(moves[:4]):
        struct.pack_into('<H', p, 0x28 + 2 * k, m)
        p[0x30 + k] = pps[k]
    ivs_game = [0] * 6
    for i, g in enumerate(_GAME_ORDER):
        ivs_game[g] = ivs[i] & 31
    ivword = sum(v << (5 * k) for k, v in enumerate(ivs_game))
    struct.pack_into('<I', p, 0x38, ivword)
    p[0x40] = (2 if female else 0) | (4 if genderless else 0)
    p[0x41] = nature
    p[0x42] = 1 if hidden else 0
    p[0x48:0x5E] = write_text(name, 11, pad_end=True)
    p[0x5F] = origin
    p[0x68:0x78] = write_text(ot, 8)
    p[0x7B:0x7E] = bytes(met_date)
    struct.pack_into('<H', p, 0x80, met_place)
    p[0x83] = ball
    p[0x84] = (met_level & 0x7F) | (0x80 if ot_female else 0)
    struct.pack_into('<H', p, 6, checksum(p))
    return bytes(p)
