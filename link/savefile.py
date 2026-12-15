"""A Pokémon Boundless Black 2 save: party, boxes and trainer, read and written.

The game data starts at 0x00000, and the game keeps an identical second copy
of it at 0xC5000 (the DSi's .sav is 1 MB). The game only accepts the save while
the two copies agree, so every change is written to both:

  0x00000  box names                 block 0
  0x00400  boxes 1-24, 0x1000 each   blocks 1-24 (30 x 136 bytes + footer)
  0x18E00  party                     block 26 (count at +4, 6 x 220 bytes from +8)
  0x19400  trainer                   block 27 (name +4, TID +0x14, SID +0x16,
                                              language +0x1E, game +0x1F, gender +0x21)
  0x36200  checksum table (0xB4 bytes, its own checksum at 0x362C2)

Each block ends with a footer whose CRC-16/CCITT sits at block + length + 2,
and is repeated in the checksum table at 0x36200 + 2 * block. (The hack added
16 more boxes at 0x25F00, blocks 73-88; the link leaves those alone.)

Boundless also seals the regular data against tampering. Its own save area
"B2DEXEXT" has two slots (0x80000 and 0xA0000); the newest one (its counter at
+0x14 equals the table's at 0x362B4) stores at +0x34 a SHA-256 of
"B2DEX-native-v2\0", then for each of the 90 blocks its index and size (u32 LE)
and its bytes, then 0x36200-0x362C4. At +0x54 it stores a SHA-256 of its own
0x80-byte header (with +0x54..+0x74 zeroed) and its payload. A save whose seal
doesn't match is reported as corrupted, so every write updates both hashes.

Every write first copies the original file to the backups folder, then writes
the file in place (same file on the SD card, as the DSi does) and reads it back
to check.
"""
import hashlib
import os
import shutil
import struct
import time

import gen5

MAIN_LEN = 0x362C4    # one copy of the game data: up to the checksum table's own CRC
MIRROR_OFF = 0xC5000  # the game's second copy
GAME_SIZE = MIRROR_OFF + MAIN_LEN
EXT_SLOTS = (0x80000, 0xA0000)
NATIVE_TAG = b'B2DEX-native-v2\0'
BLOCKS = (  # (index, size, offset) of the 90 blocks the game checks, in order
    (0, 0x3e0, 0x0), (1, 0xff0, 0x400), (2, 0xff0, 0x1400), (3, 0xff0, 0x2400),
    (4, 0xff0, 0x3400), (5, 0xff0, 0x4400), (6, 0xff0, 0x5400), (7, 0xff0, 0x6400),
    (8, 0xff0, 0x7400), (9, 0xff0, 0x8400), (10, 0xff0, 0x9400), (11, 0xff0, 0xa400),
    (12, 0xff0, 0xb400), (13, 0xff0, 0xc400), (14, 0xff0, 0xd400), (15, 0xff0, 0xe400),
    (16, 0xff0, 0xf400), (17, 0xff0, 0x10400), (18, 0xff0, 0x11400), (19, 0xff0, 0x12400),
    (20, 0xff0, 0x13400), (21, 0xff0, 0x14400), (22, 0xff0, 0x15400), (23, 0xff0, 0x16400),
    (24, 0xff0, 0x17400), (25, 0x9ec, 0x18400), (26, 0x534, 0x18e00), (27, 0xb0, 0x19400),
    (28, 0xa8, 0x19500), (29, 0x1338, 0x19600), (30, 0x7c4, 0x1aa00), (31, 0xd54, 0x1b200),
    (32, 0x94, 0x1c000), (33, 0x658, 0x1c100), (34, 0xa94, 0x1c800), (35, 0x1ac, 0x1d300),
    (36, 0x3ec, 0x1d500), (37, 0x5c, 0x1d900), (38, 0x1e0, 0x1da00), (39, 0xa8, 0x1dc00),
    (40, 0x460, 0x1dd00), (41, 0x1400, 0x1e200), (42, 0x2a4, 0x1f700), (43, 0xe0, 0x1fa00),
    (44, 0x34c, 0x1fb00), (45, 0x4e0, 0x1ff00), (46, 0xf8, 0x20400), (47, 0x2fc, 0x20500),
    (48, 0x94, 0x20800), (49, 0x35c, 0x20900), (50, 0x1d4, 0x20d00), (51, 0x1e0, 0x20f00),
    (52, 0xf0, 0x21100), (53, 0x1b4, 0x21200), (54, 0x4dc, 0x21400), (55, 0x34, 0x21900),
    (56, 0x3c, 0x21a00), (57, 0x1ac, 0x21b00), (58, 0xb90, 0x21d00), (59, 0xac, 0x22900),
    (60, 0x850, 0x22a00), (61, 0x284, 0x23300), (62, 0x10, 0x23600), (63, 0xa8, 0x23700),
    (64, 0x16c, 0x23800), (65, 0x80, 0x23a00), (66, 0xfc, 0x23b00), (67, 0x16a8, 0x23c00),
    (68, 0x498, 0x25300), (69, 0x60, 0x25800), (70, 0xfc, 0x25900), (71, 0x3e4, 0x25a00),
    (72, 0xf0, 0x25e00), (73, 0xff0, 0x25f00), (74, 0xff0, 0x26f00), (75, 0xff0, 0x27f00),
    (76, 0xff0, 0x28f00), (77, 0xff0, 0x29f00), (78, 0xff0, 0x2af00), (79, 0xff0, 0x2bf00),
    (80, 0xff0, 0x2cf00), (81, 0xff0, 0x2df00), (82, 0xff0, 0x2ef00), (83, 0xff0, 0x2ff00),
    (84, 0xff0, 0x30f00), (85, 0xff0, 0x31f00), (86, 0xff0, 0x32f00), (87, 0xff0, 0x33f00),
    (88, 0xff0, 0x34f00), (89, 0x290, 0x35f00),
)
BOXES = 24
BOX_SLOTS = 30
BOX_OFF, BOX_STRIDE, BOX_LEN = 0x400, 0x1000, 0xFF0
PARTY_OFF, PARTY_LEN, PARTY_BLOCK = 0x18E00, 0x534, 26
TRAINER_OFF, TRAINER_LEN, TRAINER_BLOCK = 0x19400, 0xB0, 27
TABLE_OFF, TABLE_LEN, TABLE_CHK = 0x36200, 0xB4, 0x362C2


def crc16(data, c=0xFFFF):
    for x in data:
        c ^= x << 8
        for _ in range(8):
            c = ((c << 1) ^ 0x1021) & 0xFFFF if c & 0x8000 else (c << 1) & 0xFFFF
    return c


class SaveError(Exception):
    pass


class Save:
    def __init__(self, path=None, data=None):
        """A save on disk (path), or one sent by the DSi app (data, with no path)."""
        self.path = path
        if data is None:
            with open(path, 'rb') as f:
                data = f.read()
        self.data = bytearray(data)
        self.validate()

    # ---- structure ----------------------------------------------------------

    def _block_ok(self, off, length, index):
        c = crc16(self.data[off:off + length])
        footer = struct.unpack_from('<H', self.data, off + length + 2)[0]
        table = struct.unpack_from('<H', self.data, TABLE_OFF + 2 * index)[0]
        return c == footer == table

    def native_hash(self):
        h = hashlib.sha256(NATIVE_TAG)
        for i, size, off in BLOCKS:
            h.update(struct.pack('<II', i, size))
            h.update(self.data[off:off + size])
        h.update(self.data[TABLE_OFF:MAIN_LEN])
        return h.digest()

    def _ext_hash(self, base):
        hdr = bytearray(self.data[base:base + 0x80])
        hdr[0x54:0x74] = bytes(0x20)
        length = struct.unpack_from('<I', hdr, 0xC)[0]
        return hashlib.sha256(bytes(hdr) + self.data[base + 0x80:base + 0x80 + length]).digest()

    def _ext_slot(self):
        """The Boundless seal that covers the current data (the newest slot)."""
        counter = struct.unpack_from('<I', self.data, 0x362B4)[0]
        for base in EXT_SLOTS:
            if self.data[base:base + 8] == b'B2DEXEXT' and struct.unpack_from('<I', self.data, base + 0x14)[0] == counter:
                return base
        return None

    def validate(self):
        if len(self.data) < GAME_SIZE:
            raise SaveError('this file is too small to be a Boundless Black 2 save')
        bad = [i for i, size, off in BLOCKS if not self._block_ok(off, size, i)]
        if crc16(self.data[TABLE_OFF:TABLE_OFF + TABLE_LEN]) != struct.unpack_from('<H', self.data, TABLE_CHK)[0]:
            bad.append('table')
        if bad:
            raise SaveError(f'this does not look like a Boundless Black 2 save (checksums differ in blocks {bad})')
        if self.data[:MAIN_LEN] != self.data[MIRROR_OFF:MIRROR_OFF + MAIN_LEN]:
            raise SaveError("the save's two copies don't match. Load it in the game and save once, "
                            "then try again")
        ext = self._ext_slot()
        if ext is None or self.data[ext + 0x34:ext + 0x54] != self.native_hash() \
                or self.data[ext + 0x54:ext + 0x74] != self._ext_hash(ext):
            raise SaveError("the save's Boundless seal doesn't match its data (the game would call it "
                            "corrupted). Load it in the game and save once, then try again")

    def _seal(self):
        """After a change: second copy, then the Boundless seal over the new data."""
        self.data[MIRROR_OFF:MIRROR_OFF + MAIN_LEN] = self.data[:MAIN_LEN]
        ext = self._ext_slot()
        if ext is None:
            raise SaveError("couldn't find the save's Boundless seal; nothing was written")
        self.data[ext + 0x34:ext + 0x54] = self.native_hash()
        self.data[ext + 0x54:ext + 0x74] = self._ext_hash(ext)

    def _fix_block(self, off, length, index):
        c = crc16(self.data[off:off + length])
        struct.pack_into('<H', self.data, off + length + 2, c)
        struct.pack_into('<H', self.data, TABLE_OFF + 2 * index, c)
        struct.pack_into('<H', self.data, TABLE_CHK, crc16(self.data[TABLE_OFF:TABLE_OFF + TABLE_LEN]))

    # ---- trainer ------------------------------------------------------------

    def trainer(self):
        d = self.data
        return {
            'name': gen5.read_text(d[TRAINER_OFF + 4:TRAINER_OFF + 0x14]),
            'tid': struct.unpack_from('<H', d, TRAINER_OFF + 0x14)[0],
            'sid': struct.unpack_from('<H', d, TRAINER_OFF + 0x16)[0],
            'language': d[TRAINER_OFF + 0x1E],
            'game': d[TRAINER_OFF + 0x1F],
            'female': d[TRAINER_OFF + 0x21] == 1,
        }

    # ---- reading ------------------------------------------------------------

    def box_names(self):
        return [gen5.read_text(self.data[4 + 0x28 * i:4 + 0x28 * i + 0x14]) or f'BOX {i + 1}' for i in range(BOXES)]

    def _box_off(self, box, slot):
        if not (0 <= box < BOXES and 0 <= slot < BOX_SLOTS):
            raise SaveError('no such box slot')
        return BOX_OFF + box * BOX_STRIDE + slot * gen5.SIZE

    def party_count(self):
        n = struct.unpack_from('<I', self.data, PARTY_OFF + 4)[0]
        return n if 0 <= n <= 6 else 0

    def party_raw(self, i):
        off = PARTY_OFF + 8 + i * gen5.PARTY_SIZE
        return bytes(self.data[off:off + gen5.SIZE])

    def box_raw(self, box, slot):
        off = self._box_off(box, slot)
        return bytes(self.data[off:off + gen5.SIZE])

    def get(self, where):
        """where = ('party', i) or ('box', box, slot) -> plain bytes or None."""
        raw = self.party_raw(where[1]) if where[0] == 'party' else self.box_raw(where[1], where[2])
        if gen5.is_empty(raw):
            return None
        plain, ok = gen5.decrypt(raw)
        if not ok or struct.unpack_from('<H', plain, 8)[0] == 0:
            return None
        return plain

    # ---- changing -----------------------------------------------------------

    def take_party(self, i):
        n = self.party_count()
        if not 0 <= i < n:
            raise SaveError('no Pokémon there')
        others = [self.get(('party', k)) for k in range(n) if k != i]
        if not any(p and not gen5.parse(p)['egg'] for p in others):
            raise SaveError('your party needs to keep at least one Pokémon that isn\'t an egg')
        plain = self.get(('party', i))
        base = PARTY_OFF + 8
        for k in range(i, n - 1):  # close the gap, as the game does
            src = base + (k + 1) * gen5.PARTY_SIZE
            self.data[base + k * gen5.PARTY_SIZE:src] = self.data[src:src + gen5.PARTY_SIZE]
        last = base + (n - 1) * gen5.PARTY_SIZE
        self.data[last:last + gen5.PARTY_SIZE] = gen5.empty_party_slot()
        struct.pack_into('<I', self.data, PARTY_OFF + 4, n - 1)
        self._fix_block(PARTY_OFF, PARTY_LEN, PARTY_BLOCK)
        return plain

    def take_box(self, box, slot):
        plain = self.get(('box', box, slot))
        if plain is None:
            raise SaveError('no Pokémon there')
        off = self._box_off(box, slot)
        self.data[off:off + gen5.SIZE] = gen5.empty_box_slot()
        self._fix_block(BOX_OFF + box * BOX_STRIDE, BOX_LEN, 1 + box)
        return plain

    def first_empty(self, prefer_box=None):
        order = list(range(BOXES))
        if prefer_box is not None and 0 <= prefer_box < BOXES:
            order.remove(prefer_box)
            order.insert(0, prefer_box)
        for b in order:
            for s in range(BOX_SLOTS):
                if gen5.is_empty(self.box_raw(b, s)):
                    return b, s
        return None

    def put_box(self, plain, box, slot):
        if not gen5.is_empty(self.box_raw(box, slot)):
            raise SaveError('that box slot is taken')
        off = self._box_off(box, slot)
        self.data[off:off + gen5.SIZE] = gen5.encrypt(plain)
        self._fix_block(BOX_OFF + box * BOX_STRIDE, BOX_LEN, 1 + box)

    # ---- writing ------------------------------------------------------------

    def sealed(self):
        """The whole file after the changes: both copies and the seal updated, checked."""
        self._seal()
        self.validate()
        return bytes(self.data)

    def write(self, backup_dir):
        """Back up the file on disk, then write this one over it (both copies, sealed)."""
        self.sealed()
        os.makedirs(backup_dir, exist_ok=True)
        stamp = time.strftime('%Y%m%d-%H%M%S')
        name = os.path.splitext(os.path.basename(self.path))[0]
        backup = os.path.join(backup_dir, f'{name} {stamp}.sav')
        n = 2
        while os.path.exists(backup):  # several writes in one second keep every backup
            backup = os.path.join(backup_dir, f'{name} {stamp}-{n}.sav')
            n += 1
        shutil.copy2(self.path, backup)
        if os.path.getsize(self.path) != len(self.data):
            raise SaveError('the save on the card changed size; nothing was written')
        # in place: the loader on the DSi finds the save where it was
        with open(self.path, 'r+b') as f:
            f.write(self.data)
            f.flush()
            os.fsync(f.fileno())
        check = Save(self.path)  # read back: raises if anything is off
        if check.data != self.data:
            shutil.copy2(backup, self.path)
            raise SaveError('the save did not read back the same; the backup was put back')
        return backup
