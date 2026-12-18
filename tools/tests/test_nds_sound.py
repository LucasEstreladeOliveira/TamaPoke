"""tools/nds_sound.py on sequences made here, with known answers.

  python3 tools/tests/test_nds_sound.py
"""
import math
import os
import struct
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..'))
import nds_sound as ns  # noqa: E402
import ndspy.soundBank as sb  # noqa: E402
import ndspy.soundSequence as ss  # noqa: E402
import ndspy.soundWave as sw  # noqa: E402


def freq(pcm, a, b):
    """The frequency of pcm[a:b] by counting rising zero crossings."""
    seg = pcm[a:b]
    ups = [i for i in range(1, len(seg)) if seg[i - 1] < 0 <= seg[i]]
    return (len(ups) - 1) * ns.RATE / (ups[-1] - ups[0])


def loudness(pcm, a, b):
    return max(abs(x) for x in pcm[a:b]) if b > a else 0


def bank_with(nd, waves=None):
    b = sb.SBNK(waveArchiveIDs=[0, None, None, None])
    b.instruments = [sb.SingleNoteInstrument(nd)]
    return b


def run(events, bank, waves=None):
    seq = ns.Sequencer(events, events[0], bank, bank.waveArchiveIDs, waves or {}, 127)
    pcm = seq.run(4.0)
    return pcm


def test_square_notes():
    events = [ss.TempoSequenceEvent(120), ss.InstrumentSwitchSequenceEvent(0, 0),
              ss.NoteSequenceEvent(69, 127, 48), ss.RestSequenceEvent(24), ss.NoteSequenceEvent(81, 127, 24),
              ss.EndTrackSequenceEvent()]
    nd = sb.NoteDefinition(3, 0, 69, 127, 127, 127, 127, 64, sb.NoteType.PSG_SQUARE_WAVE)   # release at once
    pcm = run(events, bank_with(nd))
    r = ns.RATE
    assert abs(freq(pcm, int(0.05 * r), int(0.45 * r)) - 440) < 3, freq(pcm, int(0.05 * r), int(0.45 * r))
    # a beat at 120 bpm is half a second; the rest is a quarter; then an octave up
    assert abs(freq(pcm, int(0.80 * r), int(0.97 * r)) - 880) < 6, freq(pcm, int(0.80 * r), int(0.97 * r))
    assert loudness(pcm, int(0.62 * r), int(0.72 * r)) < 0.02 * loudness(pcm, int(0.1 * r), int(0.4 * r))
    assert len(pcm) < 1.4 * r


def test_sampled_instrument():
    # one cycle of a 440 Hz sine at 8 kHz, looped, as PCM16; its base key is A4 (69)
    rate = 8000
    n = 400   # 22 cycles of 440 Hz at 8 kHz: 440 * 400 / 8000
    data = b''.join(struct.pack('<h', int(20000 * math.sin(2 * math.pi * 440 * i / rate))) for i in range(n))
    w = sw.SWAV.fromData(data, waveType=sw.WaveType.PCM16, isLooped=True, sampleRate=rate, loopOffset=0, totalLength=n // 2)
    waves = {(0, 0): ns.decode_wave(w)}
    nd = sb.NoteDefinition(0, 0, 69, 127, 127, 127, 127, 64, sb.NoteType.PCM)
    events = [ss.TempoSequenceEvent(120), ss.NoteSequenceEvent(81, 127, 96), ss.EndTrackSequenceEvent()]
    pcm = run(events, bank_with(nd), waves)
    assert abs(freq(pcm, int(0.1 * ns.RATE), int(0.9 * ns.RATE)) - 880) < 6


def test_adpcm_decodes():
    # a header (first sample 0, index 0) then nibbles that step up and down
    w = sw.SWAV.fromData(struct.pack('<hBB', 0, 0, 0) + bytes([0x77, 0xFF] * 8), waveType=sw.WaveType.ADPCM,
                         sampleRate=8000)
    s, loop, rate, looped = ns.decode_wave(w)
    assert len(s) == 32 and max(s) > 0 and rate == 8000 and not looped


if __name__ == '__main__':
    for name, fn in list(globals().items()):
        if name.startswith('test_'):
            fn()
            print('ok', name)
