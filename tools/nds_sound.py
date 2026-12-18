#!/usr/bin/env python3
"""Play a sound from a DS game's sound archive (SDAT) into PCM, on the Mac.

DS games keep their music and sound effects as note sequences (SSEQ, or
entries of a sequence archive, SSAR) played on instruments (SBNK) made of
samples (SWAR) and the DS's square-wave and noise channels. This is a small
software version of the DS sequencer and mixer: enough for short sound
effects such as the PC turning on, which TamaPoke Link plays when it boots.

Needs ndspy (python3 -m pip install --user ndspy) to read the files.

  python3 tools/nds_sound.py ROM.nds --list PC            # sound names with "PC" in them
  python3 tools/nds_sound.py ROM.nds SEQ_SE_PC_ON out.wav # one sound, as a WAV file
"""
import math
import struct
import sys
import wave

RATE = 22050                 # output sample rate
FRAME = 64 * 2728 / 33513982  # the DS sequencer's frame: about 5.2 ms (192 per second)
TICKS_PER_BEAT = 48


def _need_ndspy():
    try:
        import ndspy  # noqa: F401
    except ImportError:
        raise SystemExit('Reading the game\'s sounds needs ndspy once: python3 -m pip install --user ndspy')


# ---- the DS's volume and envelope curves (as the hardware's sound driver)

def scale(x):
    """0..127 -> tenths of a decibel (0 at 127, -72.3 dB at 0); about the DS's curve."""
    x = max(0, min(127, int(x)))
    return -723 if x == 0 else max(-723, round(400 * math.log10(x / 127)))


_ATTACK = [0x00, 0x01, 0x05, 0x0E, 0x1A, 0x26, 0x33, 0x3F, 0x49, 0x54, 0x5C, 0x64, 0x6D, 0x74, 0x7B, 0x7F, 0x84,
           0x89, 0x8F]


def attack_rate(a):
    a = 127 if a & 0x80 else a
    return _ATTACK[127 - a] if a >= 109 else 255 - a


def fall_rate(f):
    f = 127 if f & 0x80 else f
    if f == 127:
        return 0xFFFF
    if f == 126:
        return 0x3C00
    if f < 50:
        return (f * 2 + 1) & 0xFFFF
    return (0x1E00 // (126 - f)) & 0xFFFF


def sustain_level(s):
    return scale(s) << 7


SILENT = -92544  # -72.3 dB, in the envelope's units (1/128 of a tenth of a dB)


# ---- samples

_IMA_STEP = [7, 8, 9, 10, 11, 12, 13, 14, 16, 17, 19, 21, 23, 25, 28, 31, 34, 37, 41, 45, 50, 55, 60, 66, 73, 80, 88,
             97, 107, 118, 130, 143, 157, 173, 190, 209, 230, 253, 279, 307, 337, 371, 408, 449, 494, 544, 598, 658, 724,
             796, 876, 963, 1060, 1166, 1282, 1411, 1552, 1707, 1878, 2066, 2272, 2499, 2749, 3024, 3327, 3660, 4026,
             4428, 4871, 5358, 5894, 6484, 7132, 7845, 8630, 9493, 10442, 11487, 12635, 13899, 15289, 16818, 18500,
             20350, 22385, 24623, 27086, 29794, 32767]
_IMA_INDEX = [-1, -1, -1, -1, 2, 4, 6, 8]


def decode_wave(swav):
    """An SWAV -> (samples as floats in -1..1, loop start, rate, looped). Loop start in samples."""
    t = int(swav.waveType)
    d = bytes(swav.data)
    if t == 0:  # PCM8
        out = [struct.unpack_from('b', d, i)[0] / 128 for i in range(len(d))]
        loop = swav.loopOffset * 4
    elif t == 1:  # PCM16
        out = [v / 32768 for (v,) in struct.iter_unpack('<h', d[:len(d) // 2 * 2])]
        loop = swav.loopOffset * 2
    else:  # IMA-ADPCM, a 4-byte header (first sample, step index)
        pred, idx = struct.unpack_from('<hB', d, 0)
        idx = min(idx, 88)
        out = []
        for byte in d[4:]:
            for nib in (byte & 15, byte >> 4):
                step = _IMA_STEP[idx]
                diff = step >> 3
                if nib & 1:
                    diff += step >> 2
                if nib & 2:
                    diff += step >> 1
                if nib & 4:
                    diff += step
                pred = max(-32768, min(32767, pred - diff if nib & 8 else pred + diff))
                idx = max(0, min(88, idx + _IMA_INDEX[nib & 7]))
                out.append(pred / 32768)
        loop = max(0, (swav.loopOffset - 1) * 8)
    return out, min(loop, max(0, len(out) - 1)), swav.sampleRate, bool(swav.isLooped)


# ---- instruments

def note_definition(bank, program, pitch):
    """The NoteDefinition an instrument plays for `pitch`, or None."""
    if program >= len(bank.instruments) or bank.instruments[program] is None:
        return None
    ins = bank.instruments[program]
    if hasattr(ins, 'noteDefinition'):
        return ins.noteDefinition
    if hasattr(ins, 'noteDefinitions'):  # a drum set: one per key from firstPitch
        i = pitch - ins.firstPitch
        return ins.noteDefinitions[i] if 0 <= i < len(ins.noteDefinitions) else None
    for region in getattr(ins, 'regions', []):  # key split
        if pitch <= region.lastPitch:
            return region.noteDefinition
    return None


class Voice:
    def __init__(self, nd, pitch, velocity, track, length_frames, waves, rng):
        self.nd, self.pitch, self.track = nd, pitch, track
        self.vel = scale(velocity)
        self.frames_left = length_frames            # until it's released (None: held for good)
        self.kind = int(nd.type)
        self.ampl = SILENT
        self.state = 'attack'
        pick = lambda own, ovr: own if ovr is None or ovr == 255 else ovr
        self.attack = attack_rate(pick(nd.attack, track.attack))
        self.decay = fall_rate(pick(nd.decay, track.decay))
        self.sustain = sustain_level(pick(nd.sustain, track.sustain))
        self.release = fall_rate(pick(nd.release, track.release))
        self.pos = 0.0
        self.lfsr = 0x7FFF
        self.rng = rng
        self.dead = False
        if self.kind == 1:  # PCM sample
            wa = waves.get((track.bank_archives[nd.waveArchiveIDID], nd.waveID))
            if wa is None:
                self.dead = True
                return
            self.samples, self.loop, self.base_rate, self.looped = wa

    def frequency_ratio(self, semitones):
        return 2 ** (semitones / 12)

    def envelope_frame(self):
        """One sequencer frame of the ADSR envelope (as the DS driver runs it)."""
        if self.frames_left is not None:
            self.frames_left -= 1
            if self.frames_left <= 0 and self.state != 'release':
                self.state = 'release'
        if self.state == 'attack':
            self.ampl = -((self.attack * -self.ampl) >> 8)
            if self.ampl >= -1:
                self.ampl, self.state = 0, 'decay'
        elif self.state == 'decay':
            self.ampl -= self.decay
            if self.ampl <= self.sustain:
                self.ampl, self.state = self.sustain, 'sustain'
        elif self.state == 'release':
            self.ampl -= self.release
            if self.ampl <= SILENT:
                self.dead = True

    def gain(self):
        tenths = (self.ampl >> 7) + self.vel + self.track.gain()
        return 0.0 if tenths <= -723 else 10 ** (tenths / 200)

    def render(self, n):
        """n output samples at the current pitch and gain."""
        if self.dead:
            return [0.0] * n
        g = self.gain()
        semis = self.pitch + self.track.transpose + self.track.bend_semitones()
        out = []
        if self.kind == 1:
            step = self.base_rate * self.frequency_ratio(semis - self.nd.pitch) / RATE
            s, total = self.samples, len(self.samples)
            for _ in range(n):
                i = int(self.pos)
                if i >= total:
                    if not self.looped or total - self.loop <= 0:
                        self.dead = True
                        out.extend([0.0] * (n - len(out)))
                        break
                    self.pos -= total - self.loop
                    i = int(self.pos)
                f = self.pos - i
                a = s[i]
                b = s[i + 1] if i + 1 < total else (s[self.loop] if self.looped else 0.0)
                out.append((a + (b - a) * f) * g)
                self.pos += step
        elif self.kind == 2:  # square wave: duty in eighths
            freq = 440 * self.frequency_ratio(semis - 69)
            duty = (self.nd.waveID + 1) / 8 if self.nd.waveID < 7 else 0.0
            step = freq / RATE
            for _ in range(n):
                out.append((0.6 if (self.pos % 1.0) < duty else -0.6) * g)
                self.pos += step
        else:  # white noise from the DS's 15-bit shift register
            freq = 440 * self.frequency_ratio(semis - 69) * 8
            step = freq / RATE
            for _ in range(n):
                self.pos += step
                while self.pos >= 1.0:
                    self.pos -= 1.0
                    bit = self.lfsr & 1
                    self.lfsr >>= 1
                    if bit:
                        self.lfsr ^= 0x6000
                out.append((0.5 if self.lfsr & 1 else -0.5) * g)
        return out


class Track:
    def __init__(self, events, first, bank_archives, bank, seq):
        self.events = events
        self.pc = events.index(first) if first in events else None
        self.bank_archives, self.bank, self.seq = bank_archives, bank, seq
        self.wait = 0
        self.program = 0
        self.volume, self.expression, self.transpose = 127, 127, 0
        self.bend, self.bend_range = 0, 2
        self.attack = self.decay = self.sustain = self.release = None
        self.note_wait, self.tie = True, False
        self.stack = []
        self.loops = []
        self.tied = None
        self.done = self.pc is None

    def gain(self):
        return scale(self.volume) + scale(self.expression) + self.seq.gain()

    def bend_semitones(self):
        return self.bend * self.bend_range / 128

    def step(self):
        """Run events until the track has to wait (or ends)."""
        import ndspy.soundSequence as ss
        guard = 0
        while not self.done and self.wait <= 0:
            guard += 1
            if guard > 10000 or self.pc >= len(self.events):
                self.done = True
                break
            e = self.events[self.pc]
            self.pc += 1
            name = type(e).__name__
            if isinstance(e, ss.NoteSequenceEvent):
                self.seq.note(self, e.type, e.velocity if hasattr(e, 'velocity') else e.velocityAndFlag & 0x7F, e.duration)
                if self.note_wait:
                    self.wait = e.duration
            elif isinstance(e, ss.RestSequenceEvent):
                self.wait = e.duration
            elif isinstance(e, ss.InstrumentSwitchSequenceEvent):
                self.program = e.instrumentID
            elif isinstance(e, ss.BeginTrackSequenceEvent):
                self.seq.open_track(e.trackNumber, e.firstEvent)
            elif isinstance(e, ss.TempoSequenceEvent):
                self.seq.tempo = e.value
            elif isinstance(e, ss.TrackVolumeSequenceEvent):
                self.volume = e.value
            elif isinstance(e, ss.ExpressionSequenceEvent):
                self.expression = e.value
            elif isinstance(e, ss.GlobalVolumeSequenceEvent):
                self.seq.volume = e.value
            elif isinstance(e, ss.TransposeSequenceEvent):
                self.transpose = e.value - 256 if e.value > 127 else e.value
            elif isinstance(e, ss.AttackRateSequenceEvent):
                self.attack = e.value
            elif isinstance(e, ss.DecayRateSequenceEvent):
                self.decay = e.value
            elif isinstance(e, ss.SustainRateSequenceEvent):
                self.sustain = e.value
            elif isinstance(e, ss.ReleaseRateSequenceEvent):
                self.release = e.value
            elif isinstance(e, ss.MonoPolySequenceEvent):
                self.note_wait = e.value == 1   # 1: mono, notes wait for their length
            elif isinstance(e, ss.TieSequenceEvent):
                self.tie = bool(e.value)
            elif isinstance(e, ss.BeginLoopSequenceEvent):
                self.loops.append([self.pc, e.loopCount])
            elif isinstance(e, ss.EndLoopSequenceEvent):
                if self.loops:
                    start, count = self.loops[-1]
                    if count == 0 or count > 1:  # 0 loops for ever: once is enough for a sound effect
                        if count > 1:
                            self.loops[-1][1] -= 1
                            self.pc = start
                        else:
                            self.loops.pop()
                    else:
                        self.loops.pop()
            elif isinstance(e, ss.CallSequenceEvent):
                self.stack.append(self.pc)
                self.pc = self.events.index(e.destination)
            elif isinstance(e, ss.ReturnSequenceEvent):
                if self.stack:
                    self.pc = self.stack.pop()
            elif isinstance(e, ss.JumpSequenceEvent):
                self.done = True   # a jump back is a loop: a sound effect ends there
            elif isinstance(e, ss.EndTrackSequenceEvent):
                self.done = True
            elif name == 'RawDataSequenceEvent':
                pass
            # vibrato, portamento, sweeps, variables: left out (rare in short effects)


class Sequencer:
    def __init__(self, events, first, bank, bank_archives, waves, volume=127):
        self.events, self.bank, self.bank_archives, self.waves = events, bank, bank_archives, waves
        self.tempo = 120
        self.volume = volume
        self.voices = []
        self.tracks = [Track(events, first, bank_archives, bank, self)]
        self.rng = 12345

    def gain(self):
        return scale(self.volume)

    def open_track(self, n, first):
        t = Track(self.events, first, self.bank_archives, self.bank, self)
        self.tracks.append(t)

    def note(self, track, pitch, velocity, duration):
        nd = note_definition(self.bank, track.program, pitch + track.transpose)
        if nd is None:
            return
        frames = None if duration == 0 else max(1, round(duration * 240 / self.tempo))
        if track.tie and track.tied is not None and not track.tied.dead:
            track.tied.pitch = pitch
            return
        v = Voice(nd, pitch, velocity, track, frames, self.waves, self.rng)
        if not v.dead:
            self.voices.append(v)
            if track.tie:
                track.tied = v

    def run(self, max_seconds=8.0):
        out = []
        per_frame = RATE * FRAME
        acc = 0.0
        counter = 0
        frames = 0
        while frames * FRAME < max_seconds:
            # the sequencer advances one tick each time the tempo counter passes 240
            counter += self.tempo
            while counter >= 240:
                counter -= 240
                for t in list(self.tracks):
                    t.step()
                    if not t.done:
                        t.wait -= 1
            for v in self.voices:
                v.envelope_frame()
            acc += per_frame
            n = int(acc)
            acc -= n
            mix = [0.0] * n
            for v in self.voices:
                for i, x in enumerate(v.render(n)):
                    mix[i] += x
            out.extend(mix)
            self.voices = [v for v in self.voices if not v.dead]
            frames += 1
            if all(t.done for t in self.tracks) and not self.voices:
                break
        return out


def wave_table(sdat, bank):
    """Every sample the bank uses, decoded: {(wave archive id, wave id): decoded}."""
    out = {}
    for arch in bank.waveArchiveIDs:
        if arch is None or arch == 0xFFFF or arch >= len(sdat.waveArchives):
            continue
        swar = sdat.waveArchives[arch][1]
        if swar is None:
            continue
        for i, w in enumerate(swar.waves):
            out[(arch, i)] = decode_wave(w)
    return out


def sounds(sdat):
    """Every sound by name: name -> (events, first event, bank id, volume)."""
    out = {}
    for i, (name, seq) in enumerate(sdat.sequences):
        if seq is None:
            continue
        if not seq.parsed:
            seq.parse()
        out[name or f'SEQ_{i}'] = (seq.events, seq.events[0] if seq.events else None, seq.bankID, seq.volume)
    for j, (aname, arc) in enumerate(sdat.sequenceArchives):
        if arc is None:
            continue
        if not arc.parsed:
            arc.parse()
        for k, (name, s) in enumerate(arc.sequences):
            if s is None:
                continue
            out[name or f'{aname or f"SSAR_{j}"}_{k}'] = (arc.events, s.firstEvent, s.bankID, s.volume)
    return out


def render(sdat, name, max_seconds=8.0):
    """A sound by name -> 16-bit mono samples at RATE, trimmed and normalised."""
    events, first, bank_id, volume = sounds(sdat)[name]
    bank = sdat.banks[bank_id][1]
    waves = wave_table(sdat, bank)
    pcm = Sequencer(events, first, bank, bank.waveArchiveIDs, waves, volume).run(max_seconds)
    # trim the silence at the end, then bring the peak to about -1 dB
    while pcm and abs(pcm[-1]) < 1e-4:
        pcm.pop()
    peak = max((abs(x) for x in pcm), default=0) or 1
    k = 0.89 / peak
    return [max(-32768, min(32767, int(x * k * 32767))) for x in pcm]


def load_sdat_from_rom(rom_path):
    """The ROM's sound archive (the biggest .sdat file in it)."""
    _need_ndspy()
    import ndspy.rom
    import ndspy.soundArchive
    rom = ndspy.rom.NintendoDSRom.fromFile(rom_path)
    names = [n for n in rom.filenames.allFiles() if n.lower().endswith('.sdat')] if hasattr(rom.filenames, 'allFiles') \
        else [rom.filenames.filenameOf(i) for i in range(len(rom.files)) if (rom.filenames.filenameOf(i) or '').lower().endswith('.sdat')]
    if not names:
        raise SystemExit('No sound archive (.sdat) in that ROM')
    name = max(names, key=lambda n: len(rom.getFileByName(n)))
    return ndspy.soundArchive.SDAT(rom.getFileByName(name))


def find_boot_sound(sdat):
    """The PC turning on: SEQ_SE_PC_ON or the like."""
    names = list(sounds(sdat))
    for pattern in ('PC_ON', 'PC_LOGIN', 'PC_LOGON', 'PC'):
        hits = [n for n in names if pattern in n.upper() and 'SE' in n.upper()]
        if hits:
            return sorted(hits, key=len)[0]
    return None


def write_wav(path, pcm):
    with wave.open(path, 'wb') as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(RATE)
        w.writeframes(struct.pack(f'<{len(pcm)}h', *pcm))


def main():
    if len(sys.argv) < 3:
        raise SystemExit(__doc__)
    sdat = load_sdat_from_rom(sys.argv[1])
    if sys.argv[2] == '--list':
        pat = (sys.argv[3] if len(sys.argv) > 3 else '').upper()
        for n in sorted(sounds(sdat)):
            if pat in n.upper():
                print(n)
        return
    pcm = render(sdat, sys.argv[2])
    write_wav(sys.argv[3], pcm)
    print(f'{sys.argv[3]}: {len(pcm) / RATE:.2f} s')


if __name__ == '__main__':
    main()
