#!/usr/bin/env python3
"""The sounds the shows come with: how each one was made, written as a program.

There are two sets. The twelve starter shows of the gallery, in community/shows/, each have a sound in
community/sounds/. The built-in shows of the apps each have one in sounds/builtin/, all but Live Sound, which
listens to the room and must have none; sounds/builtin/sounds.json lists them for the apps, which carry them
inside.

    python3 tools/starter_sounds.py community [name …]   synthesise the starter shows' sounds (the ones named, or
                                                         all twelve) and write community/sounds/<name>.mp3
    python3 tools/starter_sounds.py builtin [id …]       the same for the built-in shows: sounds/builtin/<id>.mp3,
                                                         and then sounds/builtin/sounds.json for what is there
    python3 tools/starter_sounds.py all                  both sets
    python3 tools/starter_sounds.py check                fails unless sounds/builtin/sounds.json and the files beside
                                                         it agree, and every built-in show but Live Sound has one
    python3 tools/starter_sounds.py measure [community|builtin [name …]]
                                                         decode the MP3 files and print what they measure
    python3 tools/starter_sounds.py list                 every sound, how long it is and what it is

Every sound is made here from arithmetic alone: sines, noise from a generator with a fixed seed, filters,
plucked strings and delay lines, with nothing but Python's standard library. No recording and no sample from
anywhere else is in them. Making one hands a WAV file to LAME, which writes the MP3; `measure` decodes an MP3
with FFmpeg and counts. Neither program is needed to check the repository: the MP3 files are committed,
`check` here and tools/community.py check look only at those, and nothing in CI makes a sound again. On one
machine the same command gives the same file every time; another version of LAME, or of the C library behind
Python's sin and exp, may give other bytes for the same sound.

A sound is played in a loop for as long as its show plays (spec/show-sound.md), so each is built as one turn
of a loop:

- Its length is a whole number of its show's cycles wherever the show has a rhythm.
- Everything in it wraps round: a note that is still ringing at the end goes on at the beginning, filters and
  reverberation are run in from the end before they start at the beginning, and a tone that lasts the whole
  loop makes a whole number of waves in it. The last sample leads into the first like any sample into the
  next.
- An MP3 begins and ends with samples that are not sound, and its first frame says how many. A player that
  skips them, as it should, plays exactly the turn and loops it without a seam. So that the encoder meets
  the loop the way a listener does, the WAV it is given has the end of the turn before its beginning and the
  beginning after its end (EDGE samples each, faded in and out), and the first frame's count is then raised
  by as much (`skipping`). A player that skips nothing therefore hears the sound dip to silence and come
  back over about a tenth of a second at the turn, and no click.
- Where the sound allows, the turn is put where the sound is at its quietest; where it has a beat, a moment
  before a beat.
- A note is never only on the left or only on the right with its twin a little out of tune on the other
  side: on one speaker the two would cancel now and then. What is wide here still adds up.

All of them are stereo at 44.1 kHz, brought to the same loudness (LOUDNESS, measured as ITU-R BS.1770 says)
with peaks under CEILING, and have no steady offset.
"""

import array
import functools
import hashlib
import json
import math
import random
import shutil
import subprocess
import sys
import tempfile
import time
import wave
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

RATE = 44100
TAU = 2 * math.pi
LOUDNESS = -20.0        # LUFS, every sound
CEILING = -3.0          # dBFS before encoding; an MP3's peaks come out a little higher than what went in
EDGE = 1152             # samples of the loop's own surroundings given to the encoder at each end: one MP3 frame


# ---------------------------------------------------------------------------------------------------------
# Small things

def samples(seconds):
    return int(round(seconds * RATE))


def gain_of(decibels):
    return 10 ** (decibels / 20)


def decibels(ratio):
    return 20 * math.log10(ratio) if ratio > 0 else -200.0


NOTES = {"C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11}


def pitch(name):
    """The frequency of a note written A4, C#5 or Eb3, in equal temperament with A4 at 440 Hz."""
    step = NOTES[name[0]] + name.count("#") - name.count("b")
    octave = int(name.lstrip("ABCDEFG#b"))
    return 440.0 * 2 ** ((step - 9) / 12 + octave - 4)


def silence(count):
    return [0.0] * count


def scaled(part, gain):
    return [value * gain for value in part]


def summed(*parts):
    return [sum(values) for values in zip(*parts)]


def times(part, other):
    return [a * b for a, b in zip(part, other)]


def rms(part):
    return math.sqrt(sum(value * value for value in part) / len(part))


def peak(part):
    return max(max(part), -min(part))


def smooth(x):
    """0 to 1 without a corner at either end."""
    x = min(max(x, 0.0), 1.0)
    return x * x * (3 - 2 * x)


def add(into, at, part, gain=1.0):
    """Adds a part to a turn of the loop from sample `at` on. What does not fit before the end goes on at the
    beginning, so nothing is ever cut off."""
    size, count, done = len(into), len(part), 0
    at %= size
    while done < count:
        take = min(count - done, size - at)
        into[at:at + take] = [a + gain * b for a, b in zip(into[at:at + take], part[done:done + take])]
        done += take
        at = 0


def place(left, right, at, part, pan=0.0, gain=1.0):
    """Adds a part to both sides, from -1 (left) to 1 (right), with the same power wherever it sits."""
    angle = (min(max(pan, -1.0), 1.0) + 1) * math.pi / 4
    add(left, at, part, gain * math.cos(angle))
    add(right, at, part, gain * math.sin(angle))


def rise(count):
    """A raised cosine from 0 to 1."""
    return [0.5 - 0.5 * math.cos(math.pi * (index + 0.5) / count) for index in range(count)]


def shaped(part, attack=0.003, release=0.03):
    """A part with a soft start and an end that reaches nothing, so that it never clicks."""
    count = len(part)
    up = min(samples(attack), count // 2)
    down = min(samples(release), count - up)
    envelope = rise(up) + [1.0] * (count - up - down) + rise(down)[::-1]
    return times(part, envelope)


def to_rms(parts, level):
    """One or more sides of a stem brought, together, to a level in dB."""
    now = math.sqrt(sum(rms(part) ** 2 for part in parts) / len(parts))
    return [scaled(part, gain_of(level) / now) for part in parts]


def to_peak(parts, level):
    now = max(peak(part) for part in parts)
    return [scaled(part, gain_of(level) / now) for part in parts]


def whole(seconds, frequency):
    """The frequency nearest to this one that makes a whole number of waves in a loop of that many seconds."""
    return max(round(frequency * seconds), 1) / seconds


def slow(count, cycles, phase=0.0, hold=1):
    """A slow wave from 0 to 1 that makes a whole number of cycles in the loop: one value every `hold` samples."""
    return [0.5 - 0.5 * math.cos(TAU * (cycles * index * hold / count + phase)) for index in range(-(-count // hold))]


def picked(rng, choices):
    """Only random() is promised to give the same numbers in every version of Python, so everything is drawn with it."""
    return choices[int(rng.random() * len(choices))]


def between(rng, low, high):
    return low + (high - low) * rng.random()


# ---------------------------------------------------------------------------------------------------------
# Sources

def sine(frequency, count, phase=0.0):
    step = TAU * frequency / RATE
    return [math.sin(step * index + phase) for index in range(count)]


TABLE = 1 << 14


@functools.lru_cache(maxsize=None)
def table(harmonics):
    """One wave made of harmonics with the given strengths, to be read at any pitch. Summing harmonics keeps
    everything below a chosen frequency, which a drawn sawtooth or square would not."""
    wave_ = [sum(strength * math.sin(TAU * (number + 1) * index / TABLE) for number, strength in enumerate(harmonics))
             for index in range(TABLE)]
    top = peak(wave_)
    return [value / top for value in wave_]


def falling(count, power=1.0, odd=False):
    """Strengths of harmonics that fall off as 1/n to a power: 1 is bright like a sawtooth, 2 is soft."""
    return tuple(0.0 if odd and number % 2 == 0 else 1.0 / number ** power for number in range(1, count + 1))


def voice(harmonics, frequency, count, phase=0.0):
    wave_, step, start, mask = table(harmonics), frequency * TABLE / RATE, phase * TABLE, TABLE - 1
    return [wave_[int(start + step * index) & mask] for index in range(count)]


def noise(count, rng):
    draw = rng.random
    return [draw() - 0.5 for _ in range(count)]


def pink(count, rng):
    """Noise with the same power in every octave (Paul Kellett's three-pole filter), run in so that it loops."""
    draw, out = rng.random, []
    white = [draw() - 0.5 for _ in range(count)]
    b0 = b1 = b2 = 0.0
    for value in white[-8192:]:
        b0 = 0.99765 * b0 + value * 0.0990460
        b1 = 0.96300 * b1 + value * 0.2965164
        b2 = 0.57000 * b2 + value * 1.0526913
    append = out.append
    for value in white:
        b0 = 0.99765 * b0 + value * 0.0990460
        b1 = 0.96300 * b1 + value * 0.2965164
        b2 = 0.57000 * b2 + value * 1.0526913
        append(b0 + b1 + b2 + value * 0.1848)
    return out


def pluck(frequency, seconds, rng, ring=3.0, bright=0.5):
    """A plucked string (Karplus and Strong): a burst of noise goes round a delay line as long as one wave, and
    each time round it is averaged with its neighbour, so the high harmonics die first. An all-pass filter in
    the loop makes up the part of a sample that the line's length cannot give, which keeps it in tune."""
    count = samples(seconds)
    period = RATE / frequency - 0.5
    size = int(period - 0.1)
    part = period - size
    tune = (1 - part) / (1 + part)
    keep = 10 ** (-3 / (frequency * ring))
    line, low = [], 0.0
    for _ in range(size):                                   # the pluck itself: noise, duller for a softer touch
        low += bright * ((rng.random() - 0.5) - low)
        line.append(low)
    mean = sum(line) / size
    line = [value - mean for value in line]
    out, last, before, after, at = [], 0.0, 0.0, 0.0, 0
    append = out.append
    for _ in range(count):
        value = line[at]
        average = 0.5 * (value + last)
        last = value
        after = tune * (average - after) + before
        before = average
        line[at] = after * keep
        at += 1
        if at == size:
            at = 0
        append(value)
    top = peak(out) or 1.0
    return shaped([value / top for value in out], 0.002, min(0.08, seconds / 4))


def bell(frequency, seconds, ratio=3.5, depth=2.0, ring=3.0, depth_ring=None):
    """A bell by frequency modulation: one sine bends the phase of another, by an amount that dies away faster
    than the note does, so the stroke is bright and the ring is pure."""
    count = samples(seconds)
    carrier, bender = TAU * frequency / RATE, TAU * frequency * ratio / RATE
    fade = math.log(1000) / (ring * RATE)
    dull = math.log(1000) / ((depth_ring or ring / 3) * RATE)
    return shaped([math.exp(-fade * index) * math.sin(carrier * index + depth * math.exp(-dull * index) * math.sin(bender * index))
                   for index in range(count)], 0.004, min(0.1, seconds / 4))


def struck(frequency, seconds, partials, attack=0.002):
    """A struck bar or tine: a few sines that are not harmonics of each other, each dying at its own speed.
    `partials` holds (how many times the note's frequency, how strong, seconds to die away) for each."""
    count = samples(seconds)
    out = silence(count)
    for ratio, strength, ring in partials:
        if frequency * ratio > 15000:
            continue
        step, fade = TAU * frequency * ratio / RATE, math.log(1000) / (ring * RATE)
        length = min(count, samples(ring * 1.3))
        out[:length] = [value + strength * math.exp(-fade * index) * math.sin(step * index)
                        for index, value in enumerate(out[:length])]
    return shaped(out, attack, min(0.05, seconds / 4))


MARIMBA = ((1.0, 1.0, 1.3), (3.93, 0.3, 0.4), (9.6, 0.08, 0.14))            # a wooden bar over a tube
GLOCKENSPIEL = ((1.0, 1.0, 2.2), (2.76, 0.42, 1.1), (5.4, 0.2, 0.5), (8.93, 0.08, 0.25))   # a free metal bar
CELESTA = ((1.0, 1.0, 2.6), (2.0, 0.18, 1.6), (4.0, 0.22, 0.7), (6.27, 0.06, 0.3))


def chirp(start, end, seconds, bend=1.0):
    """A sine that slides from one frequency to another; `bend` above 1 does most of the sliding early."""
    count = samples(seconds)
    out, phase = [], 0.0
    append = out.append
    for index in range(count):
        where = (index / count) ** (1 / bend)
        phase += TAU * (start + (end - start) * where) / RATE
        append(math.sin(phase))
    return out


def sung(frequencies, levels=None, harmonics=(1.0,)):
    """A tone whose frequency is given sample by sample, and its level too: for glides. The phase runs on from
    sample to sample, so the pitch can move without a break."""
    out, phase = [], 0.0
    append = out.append
    step = TAU / RATE
    if len(harmonics) == 1:
        for frequency in frequencies:
            phase += step * frequency
            append(math.sin(phase))
    else:
        for frequency in frequencies:
            phase += step * frequency
            append(sum(strength * math.sin(phase * (number + 1)) for number, strength in enumerate(harmonics)))
    return times(out, levels) if levels else out


# ---------------------------------------------------------------------------------------------------------
# Filters. Each can be run in from the end of what it is given (`loop`), so that what comes out loops as
# what went in did.

def biquad(part, coefficients, loop=True):
    b0, b1, b2, a1, a2 = coefficients
    z1 = z2 = 0.0
    if loop:
        for value in part[-min(len(part), RATE):]:
            out = b0 * value + z1
            z1 = b1 * value - a1 * out + z2
            z2 = b2 * value - a2 * out
    result = []
    append = result.append
    for value in part:
        out = b0 * value + z1
        z1 = b1 * value - a1 * out + z2
        z2 = b2 * value - a2 * out
        append(out)
    return result


def _angles(frequency, q):
    angle = TAU * frequency / RATE
    return math.cos(angle), math.sin(angle) / (2 * q)


def lowpass(part, frequency, q=0.7071, loop=True):
    cosine, alpha = _angles(frequency, q)
    a0 = 1 + alpha
    return biquad(part, ((1 - cosine) / 2 / a0, (1 - cosine) / a0, (1 - cosine) / 2 / a0, -2 * cosine / a0, (1 - alpha) / a0), loop)


def highpass(part, frequency, q=0.7071, loop=True):
    cosine, alpha = _angles(frequency, q)
    a0 = 1 + alpha
    return biquad(part, ((1 + cosine) / 2 / a0, -(1 + cosine) / a0, (1 + cosine) / 2 / a0, -2 * cosine / a0, (1 - alpha) / a0), loop)


def bandpass(part, frequency, q=1.0, loop=True):
    cosine, alpha = _angles(frequency, q)
    a0 = 1 + alpha
    return biquad(part, (alpha / a0, 0.0, -alpha / a0, -2 * cosine / a0, (1 - alpha) / a0), loop)


def dulled(part, frequency, loop=True):
    """One pole: 6 dB an octave above the frequency. Brown noise is white noise through this, low down."""
    pull = 1 - math.exp(-TAU * frequency / RATE)
    low = 0.0
    if loop:
        for value in part[-min(len(part), RATE):]:
            low += pull * (value - low)
    out = []
    append = out.append
    for value in part:
        low += pull * (value - low)
        append(low)
    return out


def swept(part, cutoffs, q=1.0, kind="band", hold=32, loop=True):
    """A filter whose frequency moves (a state-variable filter): `cutoffs` gives it every `hold` samples."""
    damp = 1.0 / q
    low = band = 0.0
    if loop:
        blocks = min(len(cutoffs), RATE // (2 * hold))
        first = len(cutoffs) - blocks
        for block in range(first, len(cutoffs)):
            turn = 2 * math.sin(math.pi * cutoffs[block] / RATE)
            for value in part[block * hold:(block + 1) * hold]:
                low += turn * band
                band += turn * (value - low - damp * band)
    out = []
    append = out.append
    for block, cutoff in enumerate(cutoffs):
        turn = 2 * math.sin(math.pi * cutoff / RATE)
        for value in part[block * hold:(block + 1) * hold]:
            low += turn * band
            high = value - low - damp * band
            band += turn * high
            append(band if kind == "band" else low if kind == "low" else high)
    return out


# ---------------------------------------------------------------------------------------------------------
# Space

def turned(part, by):
    """The same turn of the loop, `by` samples later."""
    by %= len(part)
    return part[-by:] + part[:-by] if by else part[:]


def echoes(left, right, seconds, feedback, level=0.5, across=True):
    """Echoes of a stem that loops: each one later and quieter, going from side to side when `across`."""
    delay, out_left, out_right = samples(seconds), left[:], right[:]
    strength, number = level, 1
    while strength > 0.003:
        a, b = (right, left) if across and number % 2 else (left, right)
        add(out_left, delay * number, a, strength)
        add(out_right, delay * number, b, strength)
        strength *= feedback
        number += 1
    return out_left, out_right


def _comb(part, delay, keep, damp):
    """What comes back from a wall: the sound again after `delay`, a little duller each time."""
    out, before, edge = [], [0.0] * delay, 0.0
    near, far = keep * (1 - damp), keep * damp
    for start in range(0, len(part), delay):
        block = part[start:start + delay]
        moved = [edge] + before[:-1]
        edge = before[-1]
        before = [value + near * a + far * b for value, a, b in zip(block, before, moved)]
        out += before
    return out


def _allpass(part, delay, keep=0.5):
    """Smears a sound in time without colouring it."""
    out, held, given = [], [0.0] * delay, [0.0] * delay
    for start in range(0, len(part), delay):
        block = part[start:start + delay]
        given = [-keep * value + a + keep * b for value, a, b in zip(block, held, given)]
        held = block
        out += given
    return out


COMBS = (1116, 1188, 1277, 1356, 1422, 1491, 1557, 1617)
ALLPASSES = (556, 441, 341)


def room(send, ring=2.0, size=1.0, damp=0.3, combs=6, away=0.02):
    """Reverberation (Schroeder's and Moorer's design): combs side by side, then all-pass filters one after
    another. One side's delays are a little longer than the other's, which makes the room wide. The end of the
    send is played into the room before its beginning, so the room's ring loops too."""
    before = min(len(send), samples(ring * 1.5))
    fed = send[-before:] + send
    sides = []
    for spread in (0, 23):
        total = silence(len(fed))
        for delay in COMBS[:combs]:
            delay = int(delay * size) + spread
            keep = 10 ** (-3 * delay / (RATE * ring))
            total = [a + b for a, b in zip(total, _comb(fed, delay, keep, damp))]
        total = [(a - combs * b) / combs for a, b in zip(total, fed)]       # only what comes back, not the send itself
        for delay in ALLPASSES:
            total = _allpass(total, int(delay * size) + spread)
        sides.append(turned(total[before:], samples(away)))
    return sides


# ---------------------------------------------------------------------------------------------------------
# Loudness, and writing the file

def _weighted(part):
    """The two filters of ITU-R BS.1770: a shelf that lifts what the ear hears best, then a high-pass."""
    k = math.tan(math.pi * 1681.974450955533 / RATE)
    high, q = 10 ** (3.999843853973347 / 20), 0.7071752369554196
    band = high ** 0.4996667741545416
    a0 = 1 + k / q + k * k
    shelf = ((high + band * k / q + k * k) / a0, 2 * (k * k - high) / a0, (high - band * k / q + k * k) / a0,
             2 * (k * k - 1) / a0, (1 - k / q + k * k) / a0)
    k, q = math.tan(math.pi * 38.13547087602444 / RATE), 0.5003270373238773
    a0 = 1 + k / q + k * k
    return biquad(biquad(part, shelf), (1.0, -2.0, 1.0, 2 * (k * k - 1) / a0, (1 - k / q + k * k) / a0))


def loudness(left, right):
    """Integrated loudness in LUFS: blocks of 0.4 s, with the quiet ones left out as the standard says."""
    a, b = _weighted(left), _weighted(right)
    hop = RATE // 10
    tenths = [sum(v * v for v in a[at:at + hop]) + sum(v * v for v in b[at:at + hop])
              for at in range(0, len(a) - hop + 1, hop)]
    blocks = [sum(tenths[at:at + 4]) / (4 * hop) for at in range(len(tenths) - 3)]
    heard = [block for block in blocks if block > 10 ** ((-70 + 0.691) / 10)]
    if not heard:
        return -200.0
    gate = sum(heard) / len(heard) * 10 ** (-10 / 10)
    kept = [block for block in heard if block > gate]
    return -0.691 + 10 * math.log10(sum(kept) / len(kept))


def finished(left, right):
    """Takes out what lies under 28 Hz and any steady offset, brings the sound to LOUDNESS, and rounds off the
    rare peak that would pass CEILING."""
    sides = []
    for side in (left, right):
        side = highpass(side, 28.0)
        mean = sum(side) / len(side)
        sides.append([value - mean for value in side])
    gain = gain_of(LOUDNESS - loudness(*sides))
    sides = [scaled(side, gain) for side in sides]
    top, knee = gain_of(CEILING), gain_of(CEILING - 6)
    over = sum(1 for side in sides for value in side if abs(value) > knee)
    if max(peak(side) for side in sides) > knee:
        room_ = top - knee
        sides = [[value if -knee <= value <= knee else math.copysign(knee + room_ * math.tanh((abs(value) - knee) / room_), value)
                  for value in side] for side in sides]
    return sides[0], sides[1], over / (2 * len(left))


def write_wav(path, left, right, rng):
    """16 bits a sample, with a little noise added before rounding so that rounding adds no tone of its own."""
    draw = rng.random
    frames = array.array("h", bytes(4 * len(left)))
    frames[0::2] = array.array("h", [max(-32768, min(32767, round(value * 32767 + draw() - draw()))) for value in left])
    frames[1::2] = array.array("h", [max(-32768, min(32767, round(value * 32767 + draw() - draw()))) for value in right])
    if sys.byteorder == "big":
        frames.byteswap()
    with wave.open(str(path), "wb") as out:
        out.setnchannels(2)
        out.setsampwidth(2)
        out.setframerate(RATE)
        out.writeframes(frames.tobytes())


def with_edges(side):
    """One turn with the end of the turn, faded in, before it and the beginning, faded out, after it."""
    fade = rise(EDGE)
    return times(side[-EDGE:], fade) + side + times(side[:EDGE], fade[::-1])


def crc16(block):
    crc = 0
    for byte in block:
        crc ^= byte
        for _ in range(8):
            crc = (crc >> 1) ^ 0xA001 if crc & 1 else crc >> 1
    return crc


def skipping(path, before, after):
    """Raises the counts of samples that are not sound, at the start and at the end, in the first frame of an
    MP3 that LAME wrote, and the frame's checksum with them. The sound itself is not touched."""
    data = bytearray(path.read_bytes())
    mark = max(data.find(b"Xing", 0, 64), data.find(b"Info", 0, 64))
    if data[0] != 0xFF or mark < 0:
        raise SystemExit(f"{path.name} does not start with the frame LAME writes about the file")
    flags = int.from_bytes(data[mark + 4:mark + 8], "big")
    at = mark + 8 + (4 if flags & 1 else 0) + (4 if flags & 2 else 0) + (100 if flags & 4 else 0) + (4 if flags & 8 else 0)
    if data[at:at + 4] != b"LAME" or int.from_bytes(data[at + 34:at + 36], "big") != crc16(data[:at + 34]):
        raise SystemExit(f"{path.name}: the frame LAME writes about the file is not laid out as expected")
    counts = int.from_bytes(data[at + 21:at + 24], "big")
    start, end = (counts >> 12) + before, (counts & 0xFFF) + after
    if start > 0xFFF or end > 0xFFF:
        raise SystemExit(f"{path.name}: more samples to skip than the frame can say")
    data[at + 21:at + 24] = (start << 12 | end).to_bytes(3, "big")
    data[at + 34:at + 36] = crc16(data[:at + 34]).to_bytes(2, "big")
    path.write_bytes(data)


def program(name):
    found = shutil.which(name) or next((str(path) for path in (Path("/opt/homebrew/bin") / name, Path("/usr/local/bin") / name)
                                        if path.exists()), None)
    if not found:
        raise SystemExit(f"{name} is not installed, and this needs it")
    return found


def blocks_in(count, hold=32):
    """How many levels or frequencies, one every `hold` samples, cover that many samples."""
    return -(-count // hold)


def gained(part, levels, hold=32):
    """A part with its level set every `hold` samples, for levels that move slowly."""
    out = []
    for block, level in enumerate(levels):
        out += [value * level for value in part[block * hold:(block + 1) * hold]]
    return out


def flutter(blocks, rng, frequency, hold=32):
    """An unsteady level around 1: noise slowed down to a few changes a second, as a flame or a leaf moves."""
    pull = 1 - math.exp(-TAU * frequency * hold / RATE)
    draws = [rng.random() - 0.5 for _ in range(blocks)]
    low, out = 0.0, []
    for value in draws[-2000:] + draws:
        low += pull * (value - low)
        out.append(abs(low))
    out = out[-blocks:]
    mean = sum(out) / blocks
    return [value / mean for value in out]


def stem(count):
    return silence(count), silence(count)


def mono(left, right):
    return [(a + b) * 0.5 for a, b in zip(left, right)]


def mixed(*stems):
    """Stems, each a left and a right side, added up."""
    assert len({len(side) for pair in stems for side in pair}) == 1, "the stems are not all one turn long"
    return summed(*(pair[0] for pair in stems)), summed(*(pair[1] for pair in stems))


def led(pair, seconds=0.06):
    """A sound that begins on a beat, with the turn put a moment before that beat: a player that does not skip
    what it should then dips in the gap between two beats, and not in the beat itself."""
    return [turned(side, samples(seconds)) for side in pair]


def rested(pair, window=0.4):
    """A sound of single notes that ring for seconds, turned so that the loop begins where it is quietest: a
    note would otherwise ring across the turn, and a player that does not skip what it should would dip in
    the middle of it."""
    count, block = len(pair[0]), samples(0.05)
    blocks, span = count // block, max(1, round(window / 0.05))
    power = [sum(a * a + b * b for a, b in zip(pair[0][at * block:(at + 1) * block], pair[1][at * block:(at + 1) * block]))
             for at in range(blocks)]
    quietest = min(range(blocks), key=lambda first: sum(power[(first + step) % blocks] for step in range(span)))
    start = (quietest * block + span * block // 2) % count
    return [turned(side, count - start) for side in pair]


def detuned(harmonics, frequency, count, cents=4.0):
    """One note as three voices: one in the middle and, quieter, one a few cents low on the left and one a few
    cents high on the right. It is wide, it moves a little, and the middle voice keeps it from ever cancelling
    where left and right are added into one speaker."""
    middle = voice(harmonics, frequency, count)
    low = voice(harmonics, frequency * 2 ** (-cents / 1200), count, 0.37)
    high = voice(harmonics, frequency * 2 ** (0.8 * cents / 1200), count, 0.71)
    return [0.75 * a + 0.45 * b for a, b in zip(middle, low)], [0.75 * a + 0.45 * b for a, b in zip(middle, high)]


def held(harmonics, frequency, seconds, count, drift=(1, -2), phase=0.0):
    """A note that lasts the whole loop: it makes a whole number of waves in it, and so do a quieter voice on
    the left and one on the right, which gain or lose a wave or two on the middle one by the end."""
    exact = whole(seconds, frequency)
    middle = voice(harmonics, exact, count, phase)
    return [[0.8 * a + 0.4 * b for a, b in zip(middle, voice(harmonics, exact + waves / seconds, count, phase + 0.3 + 0.2 * side))]
            for side, waves in enumerate(drift)]


# ---------------------------------------------------------------------------------------------------------
# The sounds of the twelve starter shows of the gallery. Each function returns one turn of its loop, left and
# right.

def autumn_leaves():
    """Autumn leaves: 48 s, two turns of the show's four steps of six seconds.

    Wind that comes in a gust with every step of the show, the dry rustle and the single ticks of leaves that
    the gusts stir, and four falling phrases on a plucked string in D minor, one every two steps. The turn of
    the loop is in the lull between two gusts."""
    count, hold = samples(48), 32
    blocks = blocks_in(count, hold)
    rng = random.Random(1101)
    gust = []
    for block in range(blocks):
        x = block / blocks
        swell = (0.5 - 0.5 * math.cos(TAU * 8 * x)) ** 1.3                        # eight gusts, none at the turn
        strength = 0.6 + 0.4 * (0.5 - 0.5 * math.cos(TAU * (3 * x + 0.2)))        # and not all alike
        gust.append(0.1 + 0.9 * swell * strength)

    shared = pink(count, rng)
    wind = []
    for side in range(2):
        own = pink(count, rng)
        air = [0.6 * a + 0.8 * b for a, b in zip(shared, own)]
        air = swept(air, [260 + 520 * g for g in gust], q=0.8, hold=hold)
        wind.append(gained(air, [0.25 + 0.75 * g for g in gust], hold))
    wind = to_rms(wind, -26)

    dry = [lowpass(highpass(noise(count, rng), 2300), 7000) for _ in range(2)]
    rustle = to_rms([gained(dry[side], [g * g * f for g, f in zip(gust, flutter(blocks, rng, 9.0))], hold)
                     for side in range(2)], -36)

    ticks = stem(count)
    for _ in range(620):
        at = int(rng.random() * count)
        if rng.random() > gust[at // hold] ** 1.5:
            continue                                                             # leaves move when the wind does
        length = samples(between(rng, 0.004, 0.022))
        start = int(rng.random() * (count - length))
        grain = times(dry[0][start:start + length], rise(length // 2) + rise(length - length // 2)[::-1])
        place(ticks[0], ticks[1], at, grain, between(rng, -0.9, 0.9), between(rng, 0.25, 1.0) ** 2)
    ticks = to_peak(ticks, -22)

    plucks = stem(count)
    phrases = [(1.0, ("A4", "F4", "D4", "A3")), (13.0, ("C5", "A4", "G4", "D4")),
               (25.0, ("G4", "F4", "D4", "C4")), (37.0, ("A4", "G4", "F4", "D4"))]
    for start, notes in phrases:
        for index, name in enumerate(notes):
            at = start + index * 1.45 + between(rng, -0.04, 0.04)
            note = pluck(pitch(name), 5.5, rng, ring=3.6, bright=0.33)
            place(plucks[0], plucks[1], samples(at), note, (-0.35, 0.15, -0.1, 0.4)[index], (1.0, 0.85, 0.8, 0.9)[index])
            if index == 3:                                                       # the last note of a phrase, doubled below
                place(plucks[0], plucks[1], samples(at + 0.02), pluck(pitch(name) / 2, 5.5, rng, ring=4.0, bright=0.25), 0.1, 0.5)
    plucks = echoes(*to_peak(plucks, -13), seconds=0.45, feedback=0.3, level=0.28)

    drone = stem(count)
    for name, cycles, drift in (("D3", 2, (1, -2)), ("A3", 3, (-2, 1))):
        for side, tone in enumerate(held((1.0,), pitch(name), 48, count, drift)):
            add(drone[side], 0, gained(tone, [0.5 + 0.5 * v for v in slow(count, cycles, 0.25 * side, hold)], hold))
    drone = to_rms(drone, -38)

    wet = room(summed(mono(*plucks), scaled(mono(*ticks), 0.3)), ring=2.6, damp=0.35)
    return mixed(wind, rustle, ticks, plucks, drone, [scaled(side, 0.3) for side in wet])


def box_breathing():
    """Box breathing: 32 s, two turns of the show's four steps of four seconds.

    A soft tone that rises a major third while the lights come up (breathe in), holds there, falls again while
    they dim (breathe out) and holds low. Under it the sound of breath itself: filtered noise that brightens
    on the way in and darkens on the way out, and is silent while the breath is held. A quiet bell marks each
    corner of the box. The turn of the loop is at the end of the empty hold, the quietest moment."""
    cycle, hold = samples(16), 32
    count = 2 * cycle
    rng = random.Random(1102)
    low, high = pitch("A3"), pitch("C#4")

    def frequency_at(t):
        if t < 4:
            return low + (high - low) * smooth(t / 4)
        if t < 8:
            return high
        if t < 12:
            return high - (high - low) * smooth((t - 8) / 4)
        return low

    def level_at(t):
        if t < 4:
            return 0.12 + 0.88 * smooth(t / 4)
        if t < 8:
            return 1.0 - 0.12 * smooth((t - 4) / 4)
        if t < 12:
            return 0.88 - 0.68 * smooth((t - 8) / 4)
        return 0.2 - 0.08 * smooth((t - 12) / 4)

    frequencies = [frequency_at(index / RATE) for index in range(cycle)]
    levels = [level_at(index / RATE) for index in range(cycle)]
    waves = sum(frequencies) / RATE
    bent = [f * 2 * round(waves / 2) / waves for f in frequencies]    # a whole number of waves in a cycle, also an octave down
    upper = sung(bent, levels, harmonics=(1.0, 0.22, 0.07))
    lower = sung([f / 2 for f in bent], levels)
    both = [a + 0.35 * b for a, b in zip(upper, lower)] * 2           # the same on both sides: the room makes it wide
    tone = to_rms([both, both], -23)

    anchor = stem(count)
    swell = [0.6 + 0.4 * v for v in slow(count, 2, 0.5, hold)]                # fullest while the breath is held in
    for name, drift in (("A2", (1, -1)), ("E3", (-1, 2))):
        for side, note in enumerate(held((1.0,), pitch(name), 16, count, drift)):
            add(anchor[side], 0, gained(note, swell, hold))
    anchor = to_rms(anchor, -37)

    blocks = blocks_in(count, hold)
    breath_level, centre = [], []
    for block in range(blocks):
        t = (block * hold / RATE) % 16
        if t < 4:
            breath_level.append(0.015 + 0.55 * math.sin(math.pi * t / 4) ** 0.9)
            centre.append(500 + 1100 * smooth(t / 4))
        elif t < 8:
            breath_level.append(0.015)
            centre.append(1600 - 200 * smooth((t - 4) / 4))
        elif t < 12:
            breath_level.append(0.015 + math.sin(math.pi * (t - 8) / 4) ** 0.7)
            centre.append(1400 - 950 * smooth((t - 8) / 4))
        else:
            breath_level.append(0.015)
            centre.append(450 + 50 * smooth((t - 12) / 4))
    breath = to_rms([gained(swept(pink(count, rng), centre, q=1.1, hold=hold), breath_level, hold) for _ in range(2)], -32)

    marks = stem(count)
    for turn in range(2):
        for at, name, pan in ((0, "A4", -0.3), (4, "E5", 0.3), (8, "C#5", 0.3), (12, "A4", -0.3)):
            place(marks[0], marks[1], samples(16 * turn + at), bell(pitch(name), 3.2, ratio=2.0, depth=0.7, ring=2.4), pan)
    marks = to_peak(marks, -21)

    send = summed(scaled(mono(*tone), 0.5), mono(*marks), scaled(mono(*breath), 0.4))
    wet = room(send, ring=2.8, damp=0.4)
    return mixed(tone, anchor, breath, marks, [scaled(side, 0.3) for side in wet])


def candlelit_table():
    """Candlelit table: 33 s, two turns of the show's five steps (3.5, 2.5, 4, 3 and 3.5 seconds).

    A chord rolled on a soft plucked string each time the lights waver to a new step, a single note answering
    it, and a low warm tone under each chord. Around them the low flutter of a flame and, now and then, the
    tick of a wick. The turn comes while the last chord rings down."""
    count, hold = samples(33), 32
    blocks = blocks_in(count, hold)
    rng = random.Random(1103)
    starts = (0.0, 3.5, 6.0, 10.0, 13.0)
    lengths = (3.5, 2.5, 4.0, 3.0, 3.5)
    chords = [("D3", "A3", "C#4", "F#4"), ("B2", "F#3", "A3", "D4"), ("G2", "D3", "B3", "F#4"), ("E3", "B3", "D4", "G4"),
              ("A2", "E3", "G3", "D4"),
              ("D3", "A3", "E4", "F#4"), ("B2", "A3", "D4", "F#4"), ("G2", "B3", "D4", "F#4"), ("E3", "B3", "F#4", "G4"),
              ("A2", "G3", "C#4", "E4")]
    answers = ("A4", "D5", "B4", "G4", "E4", "F#4", "A4", "D5", "B4", "C#5")

    plucks, warm = stem(count), stem(count)
    for number, chord in enumerate(chords):
        start = 16.5 * (number // 5) + starts[number % 5]
        length = lengths[number % 5]
        roll = 0.07 if number < 5 else 0.09
        for index, name in enumerate(chord):
            note = pluck(pitch(name), 6.0, rng, ring=4.6 - 0.4 * index, bright=0.27)
            place(plucks[0], plucks[1], samples(start + roll * index), note, -0.3 + 0.2 * index, (1.0, 0.8, 0.8, 0.9)[index])
        answer = pluck(pitch(answers[number]), 4.0, rng, ring=2.8, bright=0.4)
        place(plucks[0], plucks[1], samples(start + 0.55 * length), answer, 0.35 if number % 2 else -0.35, 0.62)
        for name, strength in ((chord[0], 1.0), (chord[1], 0.6)):
            held = samples(length + 1.6)
            for side, tone in enumerate(detuned((1.0, 0.3, 0.08), pitch(name), held, cents=3.0)):
                add(warm[side], samples(start), shaped(tone, 1.2, 1.8), strength)
    plucks = to_peak(plucks, -10)
    warm = to_rms(warm, -34)

    flame = to_rms([gained(highpass(dulled(noise(count, rng), 240), 60), [0.4 + 0.6 * f for f in flutter(blocks, rng, 10.0)], hold)
                    for _ in range(2)], -41)
    wick = stem(count)
    for _ in range(14):
        tick = shaped(bandpass(noise(samples(0.004), rng), 3600, q=2.0, loop=False), 0.0005, 0.002)
        place(wick[0], wick[1], int(rng.random() * count), tick, between(rng, -0.7, 0.7), between(rng, 0.3, 1.0))
    wick = to_peak(wick, -31)

    wet = room(mono(*plucks), ring=1.8, size=0.85, damp=0.4)
    return led(mixed(plucks, warm, flame, wick, [scaled(side, 0.25) for side in wet]), 0.25)


def kick(low=46.0, high=132.0, drop=0.035, ring=0.16, seconds=0.42, beater=0.0):
    """A drum made of one sine whose pitch falls fast and whose level falls a little slower. `beater` adds the
    short knock of what hits it, which is what a small speaker lets through of a drum."""
    out, phase = [], 0.0
    for index in range(samples(seconds)):
        t = index / RATE
        phase += TAU * (low + (high - low) * math.exp(-t / drop)) / RATE
        out.append(math.sin(phase) * math.exp(-t / ring) + beater * math.sin(TAU * 1700 * t) * math.exp(-t / 0.004))
    return shaped(out, 0.001, 0.06)


def tick_of_noise(rng, seconds, ring, low, high):
    """A short burst of noise between two frequencies, dying away: a hi-hat, a shaker."""
    count = samples(seconds)
    burst = [value * math.exp(-index / (ring * RATE)) for index, value in enumerate(noise(count, rng))]
    return shaped(lowpass(highpass(burst, low, loop=False), high, loop=False), 0.0005, seconds / 3)


def clap(rng):
    """Three quick bursts of noise and a tail, as several hands never land together."""
    count = samples(0.26)
    def level(t):
        early = sum(math.exp(-(t - start) / 0.004) for start in (0.0, 0.011, 0.022) if t >= start)
        return 0.7 * early + (math.exp(-(t - 0.03) / 0.06) if t >= 0.03 else 0.0)
    burst = [value * level(index / RATE) for index, value in enumerate(noise(count, rng))]
    return shaped(highpass(bandpass(burst, 1500, q=0.9, loop=False), 700, loop=False), 0.0005, 0.05)


def dance_floor():
    """Dance floor: 32 s, sixteen bars at 120 beats a minute, eight turns of the show.

    The show changes twice a second, and so does this: a drum on every beat, a hi-hat between the beats, a clap
    on the second and fourth, a bass on the off-beats and an electric piano's chords, over four chords that
    come round every eight seconds. The first four bars are bare, the chords join in the fifth and a line of
    high notes in the ninth. The turn falls just before a beat, like every bar's end."""
    count = samples(32)
    rng = random.Random(1104)
    bar, sixteenth = 2.0, 0.125
    chords = [("A2", ("A3", "C4", "E4", "G4")), ("F2", ("F3", "A3", "C4", "E4")),
              ("C3", ("G3", "B3", "C4", "E4")), ("G2", ("G3", "B3", "D4", "E4"))]

    drums, hats, claps = stem(count), stem(count), stem(count)
    beat_drum = kick(low=52.0, high=165.0, drop=0.03, ring=0.13, beater=0.35)
    for beat in range(64):
        place(drums[0], drums[1], samples(beat * 0.5), beat_drum)
        place(hats[0], hats[1], samples(beat * 0.5 + 0.25), tick_of_noise(rng, 0.07, 0.018, 6500, 11000), 0.2)
        if beat % 2 == 1:
            place(claps[0], claps[1], samples(beat * 0.5), clap(rng), -0.1)
        if beat >= 32:                                                          # quieter ones between, in the second half
            for part in (0.125, 0.375):
                place(hats[0], hats[1], samples(beat * 0.5 + part), tick_of_noise(rng, 0.05, 0.012, 7000, 11000), -0.2, 0.35)
        if beat % 16 == 15:                                                     # an open one to end every fourth bar
            place(hats[0], hats[1], samples(beat * 0.5 + 0.25), tick_of_noise(rng, 0.3, 0.09, 6000, 10500), 0.2, 0.8)
    drums, hats, claps = to_peak(drums, -10), to_peak(hats, -18), to_peak(claps, -12)

    bass, stabs, pad, line = stem(count), stem(count), stem(count), stem(count)
    for number in range(16):
        root, tones = chords[number % 4]
        start = number * bar
        for beat in range(4):
            name_hz = pitch(root) * (2 if beat == 3 and number % 2 else 1)
            note = lowpass(voice(falling(8), name_hz, samples(0.23)), 700, loop=False)
            place(bass[0], bass[1], samples(start + beat * 0.5 + 0.25), shaped(note, 0.005, 0.07))
        for name in tones:
            for side, tone in enumerate(detuned(falling(8, 1.3), pitch(name), samples(bar + 0.3), cents=5.0)):
                add(pad[side], samples(start), shaped(tone, 0.15, 0.3))
        if number >= 4:
            for index, place_in_bar in enumerate((3, 6, 11, 14)):
                for name in tones:
                    note = bell(pitch(name), 0.6, ratio=1.0, depth=1.9, ring=0.5, depth_ring=0.16)
                    place(stabs[0], stabs[1], samples(start + place_in_bar * sixteenth), note, 0.25 if index % 2 else -0.25)
        if number >= 8:
            for step, which in enumerate((0, 1, 2, 3, 2, 1, 0, 1, 2, 3, 2, 1, 0, 1, 2, 3)):
                note = bell(pitch(tones[which]) * 2, 0.25, ratio=2.0, depth=0.6, ring=0.22)
                place(line[0], line[1], samples(start + step * sixteenth), note, 0.6 if step % 2 else -0.6, 1.0 if step % 4 == 0 else 0.6)
    pump = [0.25 + 0.75 * smooth(((block * 32 / RATE) % 0.5) / 0.32) for block in range(blocks_in(count))]   # the pad ducks under each beat
    pad = to_rms([gained(lowpass(side, 2600), pump) for side in pad], -24)
    bass = to_peak(bass, -16)
    stabs = echoes(*to_peak(stabs, -12), seconds=0.375, feedback=0.3, level=0.3)
    line = echoes(*to_peak(line, -14), seconds=0.375, feedback=0.35, level=0.35)

    send = summed(mono(*claps), scaled(mono(*stabs), 0.5), scaled(mono(*line), 0.6))
    wet = room(send, ring=1.2, size=0.8, damp=0.35)
    return led(mixed(drums, hats, claps, bass, stabs, pad, line, [scaled(side, 0.2) for side in wet]))


def deep_work():
    """Deep work: 45 s. The show has no rhythm to keep to: its lights barely move.

    A steady, deep rush of air: noise that is strongest low down and falls away smoothly towards the top, a
    little different on each side. Very quietly under it, an open fifth that swells and fades slower than
    anyone counts. Nothing in it starts or stops, so the turn is like any other moment."""
    count, hold = samples(45), 32
    rng = random.Random(1105)
    shared = noise(count, rng)
    air = []
    for side in range(2):
        own = noise(count, rng)
        deep = highpass(dulled([0.75 * a + 0.66 * b for a, b in zip(shared, own)], 150), 45)
        soft = lowpass(pink(count, rng), 1200, q=0.6)
        both = [a + b for a, b in zip(to_rms([deep], 0)[0], to_rms([soft], -9)[0])]
        air.append(gained(both, [0.96 + 0.08 * v for v in slow(count, 2 + side, 0.3 * side, hold)], hold))
    air = to_rms(air, -24)

    fifth = stem(count)
    for name, cycles, strength, drift in (("A2", 1, 1.0, (1, -2)), ("E3", 2, 0.8, (-2, 1)), ("A3", 3, 0.45, (2, -1))):
        for side, tone in enumerate(held((1.0,), pitch(name), 45, count, drift)):
            swell = [0.45 + 0.55 * v for v in slow(count, cycles, 0.2 + 0.31 * side, hold)]
            add(fifth[side], 0, gained(tone, swell, hold), strength)
    fifth = to_rms(fifth, -40)
    return mixed(air, fifth)


def trill():
    """A small bird's run of quick falling chirps."""
    out = silence(samples(0.9))
    for number in range(7):
        note = shaped(chirp(3300, 2350, 0.055), 0.008, 0.025)
        add(out, samples(number * 0.105), note, (0.5, 0.8, 1.0, 1.0, 0.9, 0.7, 0.5)[number])
    return out


def two_notes(pairs=3):
    """A high note and a lower one, over and over."""
    out = silence(samples(pairs * 0.36 + 0.1))
    for number in range(pairs):
        add(out, samples(number * 0.36), shaped(chirp(2950, 2800, 0.11), 0.012, 0.03))
        add(out, samples(number * 0.36 + 0.14), shaped(chirp(2300, 2250, 0.13), 0.012, 0.04), 0.85)
    return out


def coo():
    """A dove, low and far: three soft notes."""
    out = silence(samples(1.6))
    for at, length in ((0.0, 0.4), (0.55, 0.25), (0.9, 0.55)):
        count = samples(length)
        note = sung([470 - 30 * index / count for index in range(count)], harmonics=(1.0, 0.15))
        add(out, samples(at), shaped(note, 0.08, 0.15))
    return out


def warble():
    """A whistle that wavers quickly, three short phrases."""
    out = silence(samples(1.5))
    for number in range(3):
        count = samples(0.36)
        note = sung([2050 + 100 * number + 270 * math.sin(TAU * 14 * index / RATE) for index in range(count)])
        add(out, samples(number * 0.47), shaped(note, 0.03, 0.1), (0.8, 1.0, 0.9)[number])
    return out


def falling_whistle():
    return shaped(chirp(2700, 1850, 0.38, bend=0.7), 0.03, 0.15)


def drumming():
    """A woodpecker a long way off: quick knocks on wood."""
    out = silence(samples(1.0))
    for number in range(14):
        knock = struck(900, 0.06, ((1.0, 1.0, 0.03), (2.3, 0.5, 0.02), (4.1, 0.2, 0.012)), attack=0.0008)
        add(out, samples(number * 0.055), knock, 0.4 + 0.6 * math.sin(math.pi * (number + 1) / 15))
    return out


def forest_walk():
    """Forest walk: 35 s, one turn of the show's five steps of seven seconds.

    Wind in the trees that swells once in every step, and birds: a trill, a two-note call, a wavering whistle,
    a falling whistle, a dove and, once, a woodpecker far away. In the show a patch of sun comes in the
    second and the fourth step; there the wind brightens and the birds are busier. The turn is in a lull of
    the wind, between two calls."""
    count, hold = samples(35), 32
    blocks = blocks_in(count, hold)
    rng = random.Random(1106)

    def sun_at(t):                                                               # 1 in the second and fourth step
        return max(smooth((t - 6.5) / 1.5) - smooth((t - 13.5) / 1.5), smooth((t - 20.5) / 1.5) - smooth((t - 27.5) / 1.5))

    gust, sun = [], []
    for block in range(blocks):
        x = block / blocks
        swell = (0.5 - 0.5 * math.cos(TAU * 5 * x)) ** 1.2
        strength = 0.55 + 0.45 * (0.5 - 0.5 * math.cos(TAU * (2 * x + 0.35)))
        gust.append(0.12 + 0.88 * swell * strength)
        sun.append(sun_at(x * 35))

    shared = pink(count, rng)
    trees = []
    for side in range(2):
        own = pink(count, rng)
        air = [0.55 * a + 0.83 * b for a, b in zip(shared, own)]
        air = swept(air, [480 + 850 * g + 420 * s for g, s in zip(gust, sun)], q=0.6, hold=hold)
        trees.append(gained(air, [0.3 + 0.7 * g for g in gust], hold))
    trees = to_rms(trees, -27)
    leaves = to_rms([gained(lowpass(highpass(noise(count, rng), 3000), 8000),
                            [g * g * (0.6 + 0.4 * s) * f for g, s, f in zip(gust, sun, flutter(blocks, rng, 7.0))], hold)
                     for _ in range(2)], -39)

    calls = {"trill": trill, "two": two_notes, "coo": coo, "warble": warble, "whistle": falling_whistle, "drum": drumming}
    strength = {"trill": 0.8, "two": 0.9, "coo": 1.0, "warble": 0.85, "whistle": 0.8, "drum": 0.7}
    heard = [(1.3, "trill", -0.5, 0.3), (4.2, "coo", 0.6, 0.6), (7.4, "two", -0.2, 0.1), (9.0, "warble", 0.45, 0.2),
             (10.8, "trill", 0.7, 0.4), (12.3, "two", -0.65, 0.5), (13.2, "whistle", 0.1, 0.3), (15.8, "coo", 0.55, 0.7),
             (17.6, "drum", -0.7, 0.8), (19.4, "warble", -0.3, 0.6), (21.3, "two", 0.3, 0.1), (22.6, "trill", -0.45, 0.2),
             (24.0, "whistle", 0.6, 0.4), (24.9, "warble", -0.1, 0.3), (26.2, "trill", 0.25, 0.5), (27.3, "two", -0.7, 0.6),
             (29.8, "coo", 0.5, 0.6), (32.4, "trill", -0.6, 0.7), (33.6, "whistle", 0.35, 0.8)]
    birds, far = stem(count), silence(count)
    for at, which, pan, distance in heard:                                       # the farther, the quieter and the more echo
        call = calls[which]()
        place(birds[0], birds[1], samples(at), call, pan, strength[which] * (1 - 0.6 * distance))
        add(far, samples(at), call, strength[which] * (0.35 + 0.65 * distance))
    top = max(peak(side) for side in birds)
    birds = [scaled(side, gain_of(-21) / top) for side in birds]
    far = scaled(far, gain_of(-17) / top)

    wet = room(far, ring=1.7, size=1.3, damp=0.45, away=0.045)
    return mixed(trees, leaves, birds, [scaled(side, 0.5) for side in wet])


GLASS = ((1.0, 1.0, 4.6), (2.0, 0.2, 2.8), (4.0, 0.14, 1.3), (6.27, 0.05, 0.5))


def moonlit_room():
    """Moonlit room: 36 s, one turn of the show's six steps of six seconds.

    A dark, still chord (D minor with its ninth) whose notes swell and sink one by one, and over it a single
    glassy note for each step, with a quieter one an octave up three seconds later. In the show one pale light
    wanders from lamp to lamp; its note wanders with it, from the left to the right. Everything rings in a
    large room. The chord lasts the whole loop and each of its notes makes a whole number of waves in it."""
    count, hold = samples(36), 32
    chord = stem(count)
    drifts = ((1, -2), (-2, 1), (2, -1), (-1, 3), (3, -2))
    for number, (name, strength, cycles) in enumerate((("D2", 0.45, 1), ("A2", 0.5, 2), ("F3", 0.6, 3), ("C4", 0.5, 2), ("E4", 0.45, 3))):
        for side, tone in enumerate(held(falling(8, 1.6), pitch(name), 36, count, drifts[number], 0.13 * number)):
            swell = [0.35 + 0.65 * v for v in slow(count, cycles, 0.17 * number + 0.23 * side, hold)]
            add(chord[side], 0, gained(tone, swell, hold), strength)
    chord = to_rms([lowpass(side, 1300) for side in chord], -27)

    light = stem(count)
    for step, name in enumerate(("A4", "D5", "C5", "F5", "E5", "C5")):
        pan = -0.8 + 0.32 * step
        place(light[0], light[1], samples(0.5 + 6 * step), struck(pitch(name), 5.8, GLASS, attack=0.006), pan)
        place(light[0], light[1], samples(3.5 + 6 * step), struck(pitch(name) * 2, 4.0, GLASS, attack=0.006), pan, 0.36)
    light = to_peak(light, -11)

    wet = room(summed(mono(*light), scaled(mono(*chord), 0.25)), ring=4.5, size=1.6, damp=0.35, away=0.03)
    return mixed(chord, light, [scaled(side, 0.5) for side in wet])


def snare(rng):
    """Noise and a low tone, with the short, cut-off ring of a 1980s record."""
    count = samples(0.3)
    def level(t):
        return math.exp(-t / 0.05) + (0.32 if t < 0.2 else 0.32 * max(0.0, 1 - (t - 0.2) / 0.02))
    hiss = [value * level(index / RATE) for index, value in enumerate(noise(count, rng))]
    body = [0.5 * math.sin(TAU * 185 * index / RATE) * math.exp(-index / (0.07 * RATE)) for index in range(count)]
    return shaped(summed(lowpass(bandpass(hiss, 1800, q=0.7, loop=False), 6000, loop=False), body), 0.0008, 0.02)


def neon_alley():
    """Neon alley: 38.4 s, sixteen bars at 100 beats a minute, eight turns of the show.

    A step of the show lasts 1.2 seconds, two beats. A run of eight quick notes goes up and down a chord in
    just that time, again and again, as the colours chase down the row; under it a bass that pulses twice a
    beat, wide slow chords that open and close, a drum on the first and third beat and a snare on the second
    and fourth. Four chords, 4.8 seconds each, twice round; the second time a slow tune glides over them."""
    count, hold = samples(38.4), 32
    rng = random.Random(1108)
    slot, sixteenth = 4.8, 0.15
    chords = [("A2", (0, 7, 12, 15, 19, 15, 12, 7), ("A3", "C4", "E4", "G4")),
              ("F2", (0, 7, 12, 16, 19, 16, 12, 7), ("F3", "A3", "C4", "E4")),
              ("C3", (0, 7, 12, 16, 19, 16, 12, 7), ("G3", "C4", "E4", "B4")),
              ("G2", (0, 7, 12, 16, 19, 16, 12, 7), ("G3", "B3", "D4", "E4"))]
    tune = [(("E5", 2), ("D5", 1), ("C5", 1), ("A4", 4)), (("A4", 2), ("C5", 1), ("F5", 1), ("E5", 4)),
            (("G5", 2), ("E5", 1), ("D5", 1), ("C5", 4)), (("D5", 2), ("E5", 1), ("G5", 1), ("D5", 4))]

    bass, run, pad, drums, snares, hats, lead = (stem(count) for _ in range(7))
    for number in range(8):
        root, pattern, tones = chords[number % 4]
        start = number * slot
        for eighth in range(16):
            frequency = pitch(root) * (2 if eighth in (7, 15) else 1)
            note = lowpass(voice(falling(8), frequency, samples(0.26)), 600, loop=False)
            place(bass[0], bass[1], samples(start + eighth * 0.3), shaped(note, 0.004, 0.09))
        for step in range(32):
            frequency = pitch(root) * 2 * 2 ** (pattern[step % 8] / 12)
            note = lowpass(voice(falling(10, 1.0, odd=True), frequency, samples(0.2)), 5000, loop=False)
            note = [value * math.exp(-index / (0.12 * RATE)) for index, value in enumerate(note)]
            place(run[0], run[1], samples(start + step * sixteenth), shaped(note, 0.003, 0.03),
                  -0.5 + (step % 8) / 7.0, 1.0 if step % 8 == 0 else 0.7)
        for name in tones:
            for side, tone in enumerate(detuned(falling(12, 1.2), pitch(name), samples(slot + 0.6), cents=6.0)):
                add(pad[side], samples(start), shaped(tone, 0.4, 0.6))
        for half in range(4):                                                    # four half-bars of two beats
            place(drums[0], drums[1], samples(start + half * 1.2), kick(low=52.0, high=140.0, ring=0.17, seconds=0.5, beater=0.3))
            place(snares[0], snares[1], samples(start + half * 1.2 + 0.6), snare(rng), 0.05)
        for eighth in range(16):
            place(hats[0], hats[1], samples(start + eighth * 0.3), tick_of_noise(rng, 0.05, 0.014, 7000, 10500), -0.15,
                  1.0 if eighth % 2 == 0 else 0.5)
        if number >= 4:
            wanted = []
            for name, beats in tune[number % 4]:
                wanted += [pitch(name)] * samples(beats * 0.6)
            glide, heard, frequencies = 1 - math.exp(-1 / (0.035 * RATE)), wanted[0], []
            for index, target in enumerate(wanted):                              # each note slides into the next
                heard += glide * (target - heard)
                frequencies.append(heard * (1 + 0.005 * math.sin(TAU * 5.2 * index / RATE)))
            place(lead[0], lead[1], samples(start), shaped(sung(frequencies, harmonics=(1.0, 0.3, 0.12)), 0.08, 0.5), 0.1)
    sweep = [900 + 2300 * math.sin(math.pi * ((block * hold / RATE) % slot) / slot) ** 2 for block in range(blocks_in(count, hold))]
    pad = to_rms([swept(side, sweep, q=1.4, kind="low", hold=hold) for side in pad], -24)
    drums, snares, hats = to_peak(drums, -11), to_peak(snares, -13), to_peak(hats, -19)
    bass = to_peak(bass, -17)
    run = echoes(*to_peak(run, -13), seconds=0.45, feedback=0.35, level=0.3)
    lead = echoes(*to_peak(lead, -16), seconds=0.45, feedback=0.3, level=0.25)

    send = summed(scaled(mono(*snares), 0.5), scaled(mono(*run), 0.3), scaled(mono(*lead), 0.6), scaled(mono(*pad), 0.2))
    wet = room(send, ring=2.0, damp=0.3)
    return led(mixed(bass, run, pad, drums, snares, hats, lead, [scaled(side, 0.25) for side in wet]))


def hoot():
    """An owl: hoo, hoo-hooo."""
    out = silence(samples(1.4))
    for at, length in ((0.0, 0.22), (0.38, 0.2), (0.7, 0.55)):
        count = samples(length)
        note = sung([342 - 26 * index / count for index in range(count)], harmonics=(1.0, 0.18, 0.05))
        add(out, samples(at), shaped(note, 0.06, 0.12))
    return out


def pumpkin_night():
    """Pumpkin night: 32 s, two turns of the show's five steps (4, 4, 3, 2 and 3 seconds).

    Spooky the way a pumpkin lantern is. A music box picks out A minor with one wrong note in it for the eight
    seconds of orange and purple, a thin wavering voice glides above it and a reedy tone holds below. When the
    green creeps in, a low plucked line creeps up with it, a semitone at a time, from one side to the other.
    When the room goes dim everything stops but the wind, and an owl calls. Then a dark bell, and the music
    box finds its way back down to where it began."""
    cycle, hold = 16.0, 32
    count = samples(32)
    blocks = blocks_in(count, hold)
    rng = random.Random(1109)
    tunes = [("A4", "C5", "E5", "C5", "A4", "C5", "Eb5", "C5", "G#4", "B4", "E5", "B4", "A4", "E5", "A5", "E5"),
             ("A5", "E5", "C5", "E5", "A5", "Eb5", "C5", "Eb5", "B4", "E5", "G#5", "E5", "A5", "E5", "C5", "A4")]

    box, creep, owl, gong = stem(count), stem(count), stem(count), stem(count)
    for turn in range(2):
        start = turn * cycle
        for index, name in enumerate(tunes[turn]):
            note = struck(pitch(name), 1.8, GLOCKENSPIEL)
            place(box[0], box[1], samples(start + index * 0.5), note, 0.3 if index % 2 else -0.3, 0.7 if index % 2 else 1.0)
        for index, name in enumerate(("E5", "D5", "C5", "B4", "G#4")):           # the way back down
            place(box[0], box[1], samples(start + 13.5 + index * 0.5), struck(pitch(name), 1.8, GLOCKENSPIEL), 0.3 if index % 2 else -0.3,
                  0.55 + 0.08 * index)
        for index, name in enumerate(("A2", "Bb2", "B2", "C3", "C#3", "D3")):
            note = pluck(pitch(name), 1.6, rng, ring=1.2, bright=0.3)
            place(creep[0], creep[1], samples(start + 8 + index * 0.5), note, -0.6 + 0.24 * index, 0.5 + 0.1 * index)
        place(owl[0], owl[1], samples(start + 11.4), hoot(), 0.5 if turn else -0.5)
        place(gong[0], gong[1], samples(start + 13.0), bell(pitch("A3"), 3.2, ratio=1.41, depth=2.4, ring=2.6, depth_ring=0.9), 0.0)
    box, creep, owl, gong = to_peak(box, -12), to_peak(creep, -12), to_peak(owl, -17), to_peak(gong, -15)

    points = [(0.0, "E4"), (1.5, "E4"), (2.2, "A4"), (4.0, "A4"), (4.6, "C5"), (6.0, "C5"), (6.6, "B4"), (8.0, "B4"),
              (11.0, "Eb5"), (13.2, "E5"), (14.5, "E5"), (15.6, "E4"), (16.0, "E4")]

    def voice_at(t):
        for (a, low), (b, high) in zip(points, points[1:]):
            if t < b:
                return pitch(low) * (pitch(high) / pitch(low)) ** smooth((t - a) / (b - a))
        return pitch(points[-1][1])

    def strength_at(t):                                                          # gone while the room is dim
        return 0.75 * (1 - smooth((t - 10.4) / 0.8)) + smooth((t - 13.2) / 0.6) * (1 - 0.25 * smooth((t - 15.0) / 1.0))

    one = samples(cycle)
    waver = whole(cycle, 5.3)
    pitches = [voice_at(index / RATE) * (1 + 0.012 * math.sin(TAU * waver * index / RATE)) for index in range(one)]
    waves = sum(pitches) / RATE
    pitches = [value * round(waves) / waves for value in pitches]               # a whole number of waves in a turn
    thin = sung(pitches, [strength_at(index / RATE) for index in range(one)], harmonics=(1.0, 0.12, 0.05))
    thin = to_peak([gained(thin * 2, [0.8 + 0.2 * v for v in slow(count, 1, 0.5 * side, hold)], hold) for side in (1, 0)], -20)

    dim = [1 - 0.8 * (smooth((t - 10.6) / 0.6) - smooth((t - 13.0) / 0.5))
           for t in ((block * hold / RATE) % cycle for block in range(blocks))]
    reed = stem(count)
    for name, strength, drift in (("A2", 1.0, (1, -1)), ("E3", 0.7, (-1, 2)), ("A3", 0.4, (2, -1))):
        for side, tone in enumerate(held((1.0, 0.5, 0.33, 0.1, 0.12), pitch(name), 16, count, drift)):
            add(reed[side], 0, gained(tone, dim, hold), strength)
    reed = to_rms(reed, -33)

    howl = []
    for side in range(2):
        centre = [520 + 260 * math.sin(TAU * (3 * block / blocks + 0.2 * side)) + 140 * math.sin(TAU * (5 * block / blocks + 0.4))
                  for block in range(blocks)]
        loud = [0.35 + 0.65 * (smooth((t - 10.4) / 0.9) - smooth((t - 13.0) / 0.9))
                for t in ((block * hold / RATE) % cycle for block in range(blocks))]
        howl.append(gained(swept(pink(count, rng), centre, q=5.0, hold=hold), loud, hold))
    howl = to_rms(howl, -34)

    send = summed(mono(*box), scaled(mono(*owl), 1.2), scaled(mono(*thin), 0.8), mono(*gong), scaled(mono(*creep), 0.4))
    wet = room(send, ring=2.4, damp=0.35)
    return led(mixed(box, creep, owl, gong, thin, reed, howl, [scaled(side, 0.3) for side in wet]))


def sorbet():
    """Sorbet: 24 s, eight bars at 80 beats a minute, two turns of the show.

    A step of the show is three seconds, one bar, and each bar has its own chord as each step has its own
    colours: C, A minor, F, G, then C, E minor, F, G. A marimba plays eight notes to the bar, a soft bass sits
    under it, a shaker keeps time, small rising blips pop like bubbles, and the second time round a
    vibraphone adds a tune on top."""
    count = samples(24)
    rng = random.Random(1110)
    bar, beat = 3.0, 0.75
    chords = [("C3", ("C4", "E4", "G4", "C5", "E5")), ("A2", ("A3", "C4", "E4", "A4", "C5")),
              ("F2", ("A3", "C4", "F4", "A4", "C5")), ("G2", ("G3", "B3", "D4", "G4", "B4")),
              ("C3", ("C4", "E4", "G4", "C5", "E5")), ("E2", ("G3", "B3", "E4", "G4", "B4")),
              ("F2", ("A3", "C4", "F4", "A4", "C5")), ("G2", ("G3", "B3", "D4", "G4", "B4"))]
    orders = ((0, 2, 3, 2, 4, 2, 3, 1), (0, 3, 2, 4, 3, 2, 1, 2))
    tune = [(("E5", 1), ("G5", 1), ("C6", 2)), (("B5", 1), ("G5", 1), ("E5", 2)),
            (("A5", 1), ("C6", 1), ("A5", 1), ("F5", 1)), (("G5", 1), ("B5", 1), ("D6", 2))]

    marimba, bass, bubbles, shaker, vibes = (stem(count) for _ in range(5))
    for number, (root, tones) in enumerate(chords):
        start = number * bar
        for eighth, which in enumerate(orders[number // 4]):
            note = struck(pitch(tones[which]), 1.3, MARIMBA, attack=0.004)
            place(marimba[0], marimba[1], samples(start + eighth * beat / 2), note, 0.45 if eighth % 2 else -0.45,
                  1.0 if eighth % 2 == 0 else 0.7)
        for at, strength in ((0.0, 1.0), (1.125, 0.7), (2.25, 0.6)):
            note = struck(pitch(root), 0.9, ((1.0, 1.0, 0.7), (2.0, 0.25, 0.3)), attack=0.004)
            place(bass[0], bass[1], samples(start + at), note, 0.0, strength)
        for sixteenth in range(16):
            place(shaker[0], shaker[1], samples(start + sixteenth * beat / 4), tick_of_noise(rng, 0.05, 0.012, 5000, 10000), 0.3,
                  (1.0, 0.35, 0.6, 0.35)[sixteenth % 4])
        for _ in range(3):
            base = between(rng, 480, 760)
            pop = shaped(chirp(base, base * 2.1, 0.07, bend=0.6), 0.004, 0.03)
            place(bubbles[0], bubbles[1], samples(start + (2 * int(rng.random() * 8) + 1) * beat / 4), pop, between(rng, -0.8, 0.8),
                  between(rng, 0.4, 0.9))
        if number >= 4:
            at = 0
            for name, beats in tune[number - 4]:
                note = bell(pitch(name), 0.6 + beats * beat, ratio=4.0, depth=0.5, ring=1.6, depth_ring=0.25)
                place(vibes[0], vibes[1], samples(start + at * beat), note, -0.1)
                at += beats
    marimba, bass, bubbles = to_peak(marimba, -11), to_peak(bass, -16), to_peak(bubbles, -18)
    shaker, vibes = to_peak(shaker, -25), to_peak(vibes, -15)

    send = summed(mono(*marimba), mono(*vibes), scaled(mono(*bubbles), 0.6))
    wet = room(send, ring=1.1, size=0.8, damp=0.3)
    return led(mixed(marimba, bass, bubbles, shaker, vibes, [scaled(side, 0.3) for side in wet]))


def sparklers():
    """Sparklers: 28.8 s, eight turns of the show's six steps of 0.6 seconds.

    The fizz of a sparkler: thousands of tiny ticks, each one a spike through a filter, thicker and thinner as
    it burns, with a faint hiss and a pop now and then. With every step of the show a high note on a
    glockenspiel jumps to another place between left and right, as the spark jumps from light to light. A
    warm, quiet chord under it all changes every two turns of the show: G, E minor, C, D."""
    count, hold = samples(28.8), 32
    blocks = blocks_in(count, hold)
    rng = random.Random(1111)
    burn = [0.55 + 0.45 * v for v in slow(count, 5, 0.1, hold)]

    burning = []
    for _ in range(3):                                                           # one in the middle and one for each side
        spikes = silence(count)
        for _ in range(3400):
            at = int(rng.random() * count)
            if rng.random() < burn[at // hold]:
                spikes[at] += (rng.random() ** 3) * (1 if rng.random() < 0.5 else -1)
        ticks = lowpass(lowpass(bandpass(highpass(spikes, 1800), 3800, q=0.9), 7000), 7000)
        pops = silence(count)
        for _ in range(34):
            pops[int(rng.random() * count)] += between(rng, 0.5, 1.0)
        pops = bandpass(pops, 1700, q=1.6)
        hiss = gained(lowpass(bandpass(noise(count, rng), 4200, q=0.7), 7000), burn, hold)
        burning.append(summed(to_rms([ticks], 0)[0], to_rms([pops], -8)[0], to_rms([hiss], -10)[0]))
    fizz = [[0.8 * a + 0.6 * b for a, b in zip(burning[0], own)] for own in burning[1:]]
    fizz = to_rms(fizz, -35)

    chords = [(("G2", "D3", "B3"), ("G5", "B5", "D6", "G6")), (("E3", "B3", "G3"), ("E5", "G5", "B5", "E6")),
              (("C3", "G3", "E4"), ("E5", "G5", "C6", "E6")), (("D3", "A3", "F#4"), ("F#5", "A5", "D6", "F#6"))]
    order = (0, 2, 1, 3, 2, 0, 3, 1, 2, 3, 1, 2)
    jumps = (0, 3, 1, 4, 2, 5)
    glints, warm = stem(count), stem(count)
    for step in range(48):
        low, high = chords[step // 12]
        pan = -0.8 + 0.32 * jumps[step % 6]
        name = high[order[step % 12]]
        place(glints[0], glints[1], samples(step * 0.6), struck(pitch(name), 1.5, GLOCKENSPIEL, attack=0.004), pan, 1.0 if step % 2 == 0 else 0.75)
        if rng.random() < 0.5:                                                   # a smaller spark between two steps
            place(glints[0], glints[1], samples(step * 0.6 + 0.3), struck(pitch(name) * 2, 0.8, GLOCKENSPIEL), -pan, 0.3)
        if step % 12 == 0:
            for note in low:
                for side, tone in enumerate(detuned(falling(6, 1.8), pitch(note), samples(7.2 + 1.5), cents=4.0)):
                    add(warm[side], samples(step * 0.6), shaped(tone, 1.2, 1.5))
    glints = to_peak(glints, -14)
    warm = to_rms([lowpass(side, 1400) for side in warm], -23)

    wet = room(summed(mono(*glints), scaled(mono(*fizz), 0.15)), ring=1.8, damp=0.3)
    return led(mixed(fizz, glints, warm, [scaled(side, 0.28) for side in wet]))


def jingle(rng):
    """One shake of sleigh bells: a handful of high tones that are not in tune with each other, and gone at once."""
    partials = tuple((between(rng, 2600, 6200) / 3000, between(rng, 0.4, 1.0), between(rng, 0.04, 0.09)) for _ in range(6))
    return struck(3000, 0.12, partials, attack=0.001)


def winter_lights():
    """Winter lights: 40 s, sixteen bars of a slow waltz, two turns of the show.

    A step of the show is five seconds: two bars of three beats. A celesta plays a tune written for this, in G
    major; a plucked bass note on the first beat of each bar and two soft plucked notes on the other two make
    it a waltz; strings hold the chord, which changes with the lights (G, E minor, C, D, then G, B minor, C,
    D); and sleigh bells keep the beat in the second half of each eight bars."""
    count = samples(40)
    rng = random.Random(1112)
    bar, beat = 2.5, 2.5 / 3
    chords = [("G2", ("B3", "D4"), ("G3", "B3", "D4")), ("E2", ("B3", "E4"), ("E3", "G3", "B3")),
              ("C3", ("C4", "E4"), ("E3", "G3", "C4")), ("D3", ("A3", "F#4"), ("F#3", "A3", "D4")),
              ("G2", ("B3", "D4"), ("G3", "B3", "D4")), ("B2", ("B3", "F#4"), ("F#3", "B3", "D4")),
              ("C3", ("C4", "E4"), ("E3", "G3", "C4")), ("D3", ("A3", "F#4"), ("F#3", "A3", "D4"))]
    tune = [(("B4", 1), ("D5", 1), ("G5", 1)), (("F#5", 2), ("D5", 1)), (("E5", 1), ("G5", 1), ("B5", 1)), (("A5", 3),),
            (("G5", 1), ("E5", 1), ("C5", 1)), (("E5", 2), ("G5", 1)), (("F#5", 1), ("E5", 1), ("D5", 1)), (("D5", 3),),
            (("B4", 1), ("D5", 1), ("G5", 1)), (("B5", 2), ("A5", 1)), (("F#5", 1), ("D5", 1), ("B4", 1)), (("D5", 3),),
            (("E5", 1), ("G5", 1), ("C6", 1)), (("B5", 2), ("G5", 1)), (("A5", 1), ("F#5", 1), ("D5", 1)), (("G5", 3),)]

    celesta, waltz, strings, bells = (stem(count) for _ in range(4))
    for number in range(16):
        start = number * bar
        root, pair, held = chords[number // 2]
        at = 0
        for name, beats in tune[number]:
            note = struck(pitch(name), 1.2 + beats * beat, CELESTA, attack=0.003)
            place(celesta[0], celesta[1], samples(start + at * beat), note, 0.15, 1.0 if at == 0 else 0.85)
            at += beats
        place(waltz[0], waltz[1], samples(start), pluck(pitch(root), 2.6, rng, ring=2.2, bright=0.3), -0.1)
        for second in (1, 2):
            for index, name in enumerate(pair):
                note = pluck(pitch(name), 1.8, rng, ring=1.5, bright=0.34)
                place(waltz[0], waltz[1], samples(start + second * beat + 0.02 * index), note, -0.35 + 0.3 * index, 0.5)
        if number % 2 == 0:
            for name in held:
                for side, tone in enumerate(detuned(falling(10, 1.4), pitch(name), samples(2 * bar + 1.0), cents=5.0)):
                    add(strings[side], samples(start), shaped(tone, 0.8, 1.0))
        if number % 8 >= 4:
            for third in range(3):
                place(bells[0], bells[1], samples(start + third * beat), jingle(rng), 0.4, 1.0 if third == 0 else 0.6)
                place(bells[0], bells[1], samples(start + (third + 0.5) * beat), jingle(rng), 0.5, 0.35)
    celesta, waltz, bells = to_peak(celesta, -11), to_peak(waltz, -14), to_peak(bells, -26)
    strings = to_rms([lowpass(side, 1600) for side in strings], -29)

    send = summed(mono(*celesta), scaled(mono(*waltz), 0.5), scaled(mono(*strings), 0.3), scaled(mono(*bells), 0.5))
    wet = room(send, ring=2.4, damp=0.3)
    return led(mixed(celesta, waltz, strings, bells, [scaled(side, 0.3) for side in wet]))


# ---------------------------------------------------------------------------------------------------------
# The sounds of the built-in shows. The same rules, and each a little shorter and lighter, because every app
# carries all of them. None is a file of the community set under another name: a show that has a cousin
# there (a breath, a dance, a flame) has a sound of its own.

def aurora():
    """Aurora: 36 s, the time the show's colours take to come round.

    A high, glassy chord that floats (E, B, F sharp, G sharp, D sharp, A sharp) in which every note swells and
    sinks at its own slow pace, as a curtain of northern light brightens and thins; a veil of air above it
    that drifts from one side to the other; and, far off, a clear note now and then. The chord lasts the whole
    loop and each note makes a whole number of waves in it."""
    seconds = 36
    count, hold = samples(seconds), 32
    blocks = blocks_in(count, hold)
    rng = random.Random(2101)
    notes = (("E3", 0.7, 1), ("B3", 0.8, 2), ("F#4", 0.75, 3), ("G#4", 0.7, 2), ("D#5", 0.5, 3), ("A#5", 0.3, 4), ("E6", 0.16, 5))
    drifts = ((1, -2), (-2, 1), (2, -1), (-1, 3), (3, -2), (-3, 2), (2, -3))
    curtain = stem(count)
    for number, (name, strength, cycles) in enumerate(notes):
        for side, tone in enumerate(held((1.0, 0.22, 0.06), pitch(name), seconds, count, drifts[number], 0.11 * number)):
            swell = [0.1 + 0.9 * v ** 1.5 for v in slow(count, cycles, 0.19 * number + 0.28 * side, hold)]
            add(curtain[side], 0, gained(tone, swell, hold), strength)
    curtain = to_rms(curtain, -24)

    veil = []
    for side in range(2):
        centre = [3300 + 1300 * math.sin(TAU * (2 * block / blocks + 0.25 * side)) + 600 * math.sin(TAU * (5 * block / blocks + 0.1))
                  for block in range(blocks)]
        level = [0.15 + 0.85 * v for v in slow(count, 3, 0.4 + 0.5 * side, hold)]
        veil.append(gained(swept(pink(count, rng), centre, q=4.0, hold=hold), level, hold))
    veil = to_rms(veil, -41)

    far = stem(count)
    for at, name, pan in ((3.0, "B5", -0.5), (9.5, "F#6", 0.4), (15.0, "G#5", 0.6), (21.5, "D#6", -0.3), (26.0, "E6", 0.2),
                          (32.0, "B5", -0.6)):
        place(far[0], far[1], samples(at), struck(pitch(name), 5.0, GLASS, attack=0.01), pan)
    far = to_peak(far, -19)

    wet = room(summed(mono(*far), scaled(mono(*curtain), 0.3)), ring=5.0, size=1.7, damp=0.3, away=0.03)
    return mixed(curtain, veil, far, [scaled(side, 0.5) for side in wet])


def cricket(carrier, pulses=3):
    """One chirp of a cricket: a few quick pulses of a high tone."""
    pulse, gap = samples(0.011), samples(0.017)
    out = silence(gap * pulses)
    for number in range(pulses):
        add(out, number * gap, [math.sin(TAU * carrier * index / RATE) * math.sin(math.pi * index / pulse) ** 2 for index in range(pulse)])
    return out


def electric_piano(frequency, seconds, touch=1.0):
    """A tine struck beside a pickup: a ring that is bright when it is struck and mellow soon after, and the
    short "ting" of the tine itself, well above the note."""
    body = bell(frequency, seconds, ratio=1.0, depth=1.5 * touch, ring=0.75 * seconds, depth_ring=1.1)
    add(body, 0, struck(frequency, min(seconds, 1.0), ((4.0, 0.14, 0.5), (7.2, 0.06, 0.18)), attack=0.002), touch)
    return body


def sunset():
    """Sunset Drift: 32 s, four chords of eight seconds.

    An electric piano, unhurried: a chord rolled every eight seconds (D major seventh, B minor seventh, G major
    seventh, A with its fourth falling to the third), two single notes after each, and the slow side-to-side
    tremolo such a piano has. A warm low tone under every chord, the top of the chord held softly an octave
    above it, and the first crickets of the evening, far off. The turn comes while the last chord rings
    down."""
    seconds, slot = 32, 8.0
    count, hold = samples(seconds), 32
    rng = random.Random(2102)
    chords = [(("D3", "A3", "C#4", "F#4"), ("A4", "F#4"), ("D2", "A2")), (("B2", "A3", "D4", "F#4"), ("D5", "B4"), ("B2", "F#3")),
              (("G2", "B3", "D4", "F#4"), ("B4", "A4"), ("G2", "D3")), (("A2", "G3", "D4", "E4"), ("E5", "C#5"), ("A2", "E3"))]
    piano, warm, above = stem(count), stem(count), stem(count)
    for number, (chord, answer, under) in enumerate(chords):
        start = number * slot
        for index, name in enumerate(chord):
            note = electric_piano(pitch(name), 6.5 - 0.3 * index)
            place(piano[0], piano[1], samples(start + 0.11 * index), note, -0.3 + 0.2 * index, (1.0, 0.8, 0.8, 0.9)[index])
        for index, name in enumerate(chord[2:]):                                 # the top of the chord again, softly
            note = electric_piano(pitch("C#4" if number == 3 and index == 0 else name), 4.0, 0.6)
            place(piano[0], piano[1], samples(start + 4.0 + 0.09 * index), note, 0.1 + 0.2 * index, 0.5)
        for index, name in enumerate(answer):
            place(piano[0], piano[1], samples(start + 2.9 + 2.6 * index), electric_piano(pitch(name), 4.5), 0.3 if index else -0.25, 0.7)
        for name, strength in zip(under, (1.0, 0.6)):
            for side, tone in enumerate(detuned((1.0, 0.3, 0.1), pitch(name), samples(slot + 2.4), cents=3.0)):
                add(warm[side], samples(start - 0.4), shaped(tone, 2.0, 2.6), strength)
        for name in chord[1:]:
            for side, tone in enumerate(detuned((1.0, 0.25, 0.08), pitch(name) * 2, samples(slot + 2.0), cents=4.0)):
                add(above[side], samples(start - 0.2), shaped(tone, 1.6, 2.4))
    wobble = whole(seconds, 4.2)
    piano = [gained(side, [1 + sign * 0.2 * math.sin(TAU * wobble * block * hold / RATE) for block in range(blocks_in(count, hold))], hold)
             for side, sign in zip(to_peak(piano, -9), (1, -1))]
    warm, above = to_rms(warm, -33), to_rms(above, -32)

    crickets = stem(count)
    for carrier, period, pan, phase, swells in ((4300, 0.64, -0.6, 0.1, 2), (4650, 0.8, 0.5, 0.33, 3), (3950, 1.0, 0.1, 0.6, 1)):
        loud = slow(count, swells, phase, hold)
        for number in range(int(round(seconds / period))):
            at = samples(number * period + phase)
            if rng.random() < 0.85:
                place(crickets[0], crickets[1], at, cricket(carrier), pan, 0.3 + 0.7 * loud[(at % count) // hold])
    crickets = to_peak(crickets, -33)

    wet = room(summed(mono(*piano), scaled(mono(*crickets), 1.5)), ring=2.2, damp=0.4)
    return led(mixed(piano, warm, above, crickets, [scaled(side, 0.28) for side in wet]), 0.3)


def ocean():
    """Ocean Tide: 27 s, three swells of nine seconds, the time the show's brightness takes to rise and fall.

    Waves on a beach, made of noise alone. Each one gathers as a low surge, breaks (the noise opens up to the
    top as it does), runs up the sand and draws back in a long hiss of foam. The three are not the same size,
    and each reaches the right side a moment after the left. The turn is where a wave has drawn back and the
    next one is only beginning to gather."""
    seconds = 27
    count, hold = samples(seconds), 32
    blocks = blocks_in(count, hold)
    rng = random.Random(2103)
    waves = ((0.0, 1.0), (9.3, 0.72), (17.8, 0.88))                             # when each begins to gather, and its size

    def shape(t, side):
        surge = crash = wash = 0.0
        for start, size in waves:
            since = (t - start - 0.22 * side) % seconds
            if since < 9.4:
                out = 1 - smooth((since - 8.4) / 1.0)
                surge += size * math.sin(math.pi * min(since / 6.0, 1.0)) ** 2
                crash += size * smooth((since - 3.0) / 0.9) * math.exp(-max(0.0, since - 3.9) / 1.5) * out
                wash += size * smooth((since - 3.7) / 1.3) * math.exp(-max(0.0, since - 5.0) / 1.9) * out
        return surge, crash, wash

    shared_low, shared_high = pink(count, rng), noise(count, rng)
    deep, body, foam = [], [], []
    for side in range(2):
        shapes = [shape(block * hold / RATE, side) for block in range(blocks)]
        low = [0.7 * a + 0.7 * b for a, b in zip(shared_low, pink(count, rng))]
        high = [0.7 * a + 0.7 * b for a, b in zip(shared_high, noise(count, rng))]
        deep.append(gained(highpass(lowpass(low, 420), 70), [0.22 + 0.78 * surge for surge, _, _ in shapes], hold))
        body.append(gained(swept(low, [480 + 4300 * min(crash, 1.0) for _, crash, _ in shapes], q=0.7, kind="low", hold=hold),
                           [0.07 + crash for _, crash, _ in shapes], hold))
        foam.append(gained(lowpass(highpass(high, 2300), 7500),
                           [(0.03 + wash) * f for (_, _, wash), f in zip(shapes, flutter(blocks, rng, 6.0))], hold))
    return mixed(to_rms(deep, -27), to_rms(body, -23), to_rms(foam, -31))


TOY = ((1.0, 1.0, 0.9), (2.0, 0.4, 0.5), (3.0, 0.2, 0.35), (4.2, 0.12, 0.2), (6.3, 0.12, 0.12))   # a toy piano's tine
SCALE = ("C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B")


def rainbow():
    """Rainbow Wheel: 24 s, twelve bars of two seconds, once round all twelve keys.

    The colour wheel has no end and neither has this: every bar is in the key a fifth above the bar before (C,
    G, D, A, E and on), so after twelve bars it is back where it began, as the colours are. A toy piano runs
    up and down each key's chord, a bass gives its root, soft chords hold it together, a small block of wood
    ticks on the second and fourth beat, and a triangle rings in every other bar."""
    count = samples(24)
    bar, eighth = 2.0, 0.25
    piano, bass, pad, block, triangle = (stem(count) for _ in range(5))
    for number in range(12):
        key = (7 * number) % 12                                                  # semitones above C
        root = pitch("C4") * 2 ** (key / 12)
        start = number * bar
        for index, steps in enumerate((0, 4, 7, 12, 16, 12, 7, 4)):
            note = struck(root * 2 ** (steps / 12), 1.1, TOY, attack=0.003)
            place(piano[0], piano[1], samples(start + index * eighth), note, 0.4 if index % 2 else -0.4, 1.0 if index % 4 == 0 else 0.72)
        low = pitch(SCALE[key] + ("3" if key < 5 else "2"))                      # from F2 up to E3
        for at, strength in ((0.0, 1.0), (0.75, 0.6), (1.0, 0.8), (1.75, 0.5)):
            note = struck(low, 0.7, ((1.0, 1.0, 0.6), (2.0, 0.4, 0.35), (3.0, 0.12, 0.2)), attack=0.004)
            place(bass[0], bass[1], samples(start + at), note, 0.0, strength)
        for steps in (0, 4, 7):
            frequency = root / 2 * 2 ** (steps / 12)
            for side, tone in enumerate(detuned(falling(6, 1.5), frequency, samples(bar + 0.5), cents=4.0)):
                add(pad[side], samples(start - 0.1), shaped(tone, 0.25, 0.5))
        for beat in (1, 3):
            tock = struck(1150, 0.07, ((1.0, 1.0, 0.035), (2.6, 0.4, 0.02)), attack=0.001)
            place(block[0], block[1], samples(start + beat * 0.5), tock, 0.25, 1.0 if beat == 1 else 0.8)
        if number % 2:
            ting = struck(3520, 0.9, ((1.0, 1.0, 0.7), (2.76, 0.35, 0.35), (5.4, 0.12, 0.15)), attack=0.001)
            place(triangle[0], triangle[1], samples(start + 1.0), ting, -0.35)
    piano, bass, block, triangle = to_peak(piano, -11), to_peak(bass, -15), to_peak(block, -22), to_peak(triangle, -25)
    pad = to_rms([lowpass(side, 2200) for side in pad], -27)

    wet = room(summed(mono(*piano), scaled(mono(*block), 0.5), scaled(mono(*pad), 0.3), mono(*triangle)), ring=1.3, size=0.85, damp=0.3)
    return led(mixed(piano, bass, pad, block, triangle, [scaled(side, 0.28) for side in wet]))


def campfire():
    """Campfire: 28 s. The show flickers at random, so the sound keeps no time either.

    A wood fire and nothing else: the low, unsteady roar of the flames, the hiss of the air they draw, a
    steady fine crackle that comes in fits, sharper snaps of every size from one side or the other, and now
    and then the soft thump of a log that settles. It is all noise and spikes through filters; the turn is
    like any other moment of it."""
    seconds = 28
    count, hold = samples(seconds), 32
    blocks = blocks_in(count, hold)
    rng = random.Random(2105)
    shared = noise(count, rng)
    roar, hiss = [], []
    for side in range(2):
        low = highpass(dulled([0.7 * a + 0.7 * b for a, b in zip(shared, noise(count, rng))], 170), 70)
        roar.append(gained(low, [0.35 + 0.65 * f for f in flutter(blocks, rng, 6.0)], hold))
        hiss.append(gained(bandpass(pink(count, rng), 1300, q=0.5), [0.5 + 0.5 * f for f in flutter(blocks, rng, 3.0)], hold))
    roar, hiss = to_rms(roar, -29), to_rms(hiss, -41)

    fits = flutter(blocks, rng, 0.7)
    tracks = []
    for _ in range(3):                                                           # one in the middle and one for each side
        spikes = silence(count)
        for _ in range(1700):
            at = int(rng.random() * count)
            if rng.random() < 0.5 * fits[at // hold]:
                spikes[at] += (rng.random() ** 4) * (1 if rng.random() < 0.5 else -1)
        tracks.append(lowpass(bandpass(spikes, 2400, q=0.6), 6500))
    crackle = to_peak([[0.75 * a + 0.66 * b for a, b in zip(tracks[0], own)] for own in tracks[1:]], -17)

    snaps = stem(count)
    for _ in range(46):
        length = samples(between(rng, 0.006, 0.03))
        burst = [value * math.exp(-index / (0.3 * length)) for index, value in enumerate(noise(length, rng))]
        snap = shaped(bandpass(burst, between(rng, 900, 3200), q=1.2, loop=False), 0.0004, 0.004)
        place(snaps[0], snaps[1], int(rng.random() * count), snap, between(rng, -0.8, 0.8), between(rng, 0.25, 1.0) ** 1.5)
    for _ in range(6):
        thump = shaped(chirp(between(rng, 210, 280), 105, 0.06, bend=1.5), 0.003, 0.03)
        place(snaps[0], snaps[1], int(rng.random() * count), thump, between(rng, -0.4, 0.4), 0.8)
    snaps = to_peak(snaps, -14)
    return mixed(roar, hiss, crackle, snaps)


def rumble(rng, seconds, strikes, near):
    """One roll of thunder: low noise whose level is a handful of blows, each sudden and slow to die, the
    later ones weaker. `near` is how much of the crack itself is heard, which only a close storm has."""
    count, hold = samples(seconds), 32
    blocks = blocks_in(count, hold)
    level = [0.0] * blocks
    for _ in range(strikes):
        at = (rng.random() ** 1.6) * seconds * 0.55
        size = between(rng, 0.35, 1.0) * (1 - 0.6 * at / (seconds * 0.55))
        up, down = between(rng, 0.03, 0.18), between(rng, 0.5, 1.6)
        for block in range(int(at * RATE / hold), blocks):
            t = block * hold / RATE - at
            level[block] += size * smooth(t / up) * math.exp(-max(0.0, t - up) / down)
    tail = int(1.5 * RATE / hold)
    level = [value * smooth((blocks - 1 - block) / tail) for block, value in enumerate(level)]
    deep = to_rms([highpass(dulled(noise(count, rng), 110, loop=False), 35, loop=False)], 0)[0]
    crack = to_rms([bandpass(noise(count, rng), 380, q=0.5, loop=False)], 0)[0]
    return summed(gained(deep, level, hold), gained(crack, [near * value * value for value in level], hold))


def thunder():
    """Thunderstorm: 32 s. The show's lightning strikes when it likes, and this storm does not follow it.

    Steady rain, with the lower drumming it makes on a roof, and two rolls of thunder: one far off that goes
    on rumbling for ten seconds, and a nearer one that begins with a crack. The storm is distant, as the
    show's is: the thunder never comes at once like a blow. The turn is in the rain, after the second roll
    has died away."""
    seconds = 32
    count, hold = samples(seconds), 32
    blocks = blocks_in(count, hold)
    rng = random.Random(2106)
    shared = pink(count, rng)
    rain, roof = [], []
    for side in range(2):
        fall = [0.72 * a + 0.69 * b for a, b in zip(shared, pink(count, rng))]
        fall = lowpass(lowpass(highpass(fall, 600), 5000), 6500)
        rain.append(gained(fall, [0.8 + 0.2 * f for f in flutter(blocks, rng, 0.5)], hold))
        roof.append(lowpass(highpass(pink(count, rng), 90), 380))
    rain, roof = to_rms(rain, -33), to_rms(roof, -35)

    sky = stem(count)
    for at, length, strikes, near, pan, strength in ((3.5, 10.0, 7, 0.25, -0.3, 0.75), (17.5, 11.5, 9, 0.7, 0.25, 1.0)):
        place(sky[0], sky[1], samples(at), rumble(rng, length, strikes, near), pan, strength)
    sky = to_peak(sky, -8)
    wet = room(mono(*sky), ring=3.5, size=1.8, damp=0.5, away=0.05)
    return mixed(rain, roof, sky, [scaled(side, 0.45) for side in wet])


def running_dot():
    """Running Dot: 28.56 s, eighty-four of the show's steps of 0.34 seconds.

    One note for every step of the dot: it runs up eight notes from the left to the right and down again,
    fourteen steps there and back, and each note leaves a trail of echoes where it was, as the dot leaves
    its fading tail. A soft knock marks each end of the row. The eight notes change with every run (A minor,
    F, C, G, A minor, E minor), over one low held tone for each."""
    step, there = 0.34, 8
    run = 2 * (there - 1)
    count = samples(6 * run * step)
    scales = [("A2", ("A4", "C5", "D5", "E5", "G5", "A5", "C6", "D6")), ("F2", ("F4", "A4", "C5", "D5", "F5", "G5", "A5", "C6")),
              ("C3", ("G4", "C5", "D5", "E5", "G5", "A5", "C6", "E6")), ("G2", ("G4", "B4", "D5", "E5", "G5", "A5", "B5", "D6")),
              ("A2", ("A4", "C5", "E5", "G5", "A5", "B5", "C6", "E6")), ("E2", ("G4", "B4", "D5", "E5", "G5", "B5", "D6", "E6"))]
    dot, ends, deep = stem(count), stem(count), stem(count)
    for number, (root, notes) in enumerate(scales):
        start = number * run * step
        for index in range(run):
            position = index if index < there else run - index
            pan = -0.85 + 1.7 * position / (there - 1)
            at = samples(start + index * step)
            note = bell(pitch(notes[position]), 0.7, ratio=2.0, depth=0.8, ring=0.5)
            place(dot[0], dot[1], at, note, pan, 1.0 if position in (0, there - 1) else 0.8)
            if position in (0, there - 1):
                knock = struck(pitch(root) * 4, 0.25, ((1.0, 1.0, 0.14), (2.4, 0.3, 0.06)), attack=0.002)
                place(ends[0], ends[1], at, knock, pan * 0.8)
        for name, strength in ((root, 1.0), (notes[0], 0.35)):
            for side, tone in enumerate(detuned((1.0, 0.4, 0.15, 0.05), pitch(name), samples(run * step + 1.2), cents=3.0)):
                add(deep[side], samples(start - 0.3), shaped(tone, 0.7, 1.3), strength)
    dot = echoes(*to_peak(dot, -12), seconds=step / 2, feedback=0.5, level=0.42, across=False)
    ends, deep = to_peak(ends, -17), to_rms(deep, -31)

    wet = room(summed(mono(*dot), scaled(mono(*ends), 0.6)), ring=1.5, damp=0.35)
    return led(mixed(dot, ends, deep, [scaled(side, 0.25) for side in wet]))


def disco():
    """Disco Pulse: 32 s, sixteen bars at 120 beats a minute, the show's two steps a second.

    The beat of a 1970s dance record: a drum on every beat, an open hi-hat between the beats, hands clapping
    on the second and fourth, a bass that jumps an octave up between the beats, and a guitar's short muted
    strokes off to one side. Four chords of two bars each (E minor seventh, A seventh, D major seventh, B
    minor seventh), twice round; the second time strings hold a high line over them."""
    count = samples(32)
    rng = random.Random(2108)
    bar, sixteenth = 2.0, 0.125
    chords = [("E2", ("G3", "B3", "D4", "E4")), ("A2", ("G3", "A3", "C#4", "E4")),
              ("D2", ("F#3", "A3", "C#4", "D4")), ("B1", ("F#3", "A3", "B3", "D4"))]

    drums, hats, claps = stem(count), stem(count), stem(count)
    drum = kick(low=50.0, high=160.0, drop=0.03, ring=0.14, beater=0.35)
    for beat in range(64):
        place(drums[0], drums[1], samples(beat * 0.5), drum)
        place(hats[0], hats[1], samples(beat * 0.5 + 0.25), tick_of_noise(rng, 0.2, 0.06, 6000, 10500), 0.25)
        for part in (0.125, 0.375):
            place(hats[0], hats[1], samples(beat * 0.5 + part), tick_of_noise(rng, 0.04, 0.01, 7500, 11000), -0.2, 0.3)
        if beat % 2 == 1:
            place(claps[0], claps[1], samples(beat * 0.5), clap(rng), -0.1)
    drums, hats, claps = to_peak(drums, -10), to_peak(hats, -20), to_peak(claps, -15)

    bass, guitar, pad, strings = stem(count), stem(count), stem(count), stem(count)
    for number in range(16):
        root, tones = chords[(number // 2) % 4]
        start = number * bar
        for eighth in range(8):
            frequency = pitch(root) * (2 if eighth % 2 else 1) * (1.5 if eighth == 7 and number % 2 else 1)
            note = lowpass(voice(falling(8), frequency, samples(0.2)), 800, loop=False)
            place(bass[0], bass[1], samples(start + eighth * 0.25), shaped(note, 0.004, 0.06), 0.0, 0.85 if eighth % 2 else 1.0)
        for stroke in (2, 5, 6, 10, 13, 14):
            for index, name in enumerate(tones[1:]):
                note = pluck(pitch(name) * 2, 0.09, rng, ring=0.15, bright=0.7)
                place(guitar[0], guitar[1], samples(start + stroke * sixteenth + 0.004 * index), note, 0.45)
        if number % 2 == 0:
            for name in tones:
                for side, tone in enumerate(detuned(falling(6, 1.5), pitch(name), samples(2 * bar + 0.3), cents=5.0)):
                    add(pad[side], samples(start), shaped(tone, 0.1, 0.35))
            if number >= 8:
                for name, strength in ((tones[3], 1.0), (tones[1], 0.6)):
                    for side, tone in enumerate(detuned(falling(10, 1.3), pitch(name) * 2, samples(2 * bar + 0.4), cents=6.0)):
                        add(strings[side], samples(start), shaped(tone, 0.3, 0.6), strength)
    pump = [0.3 + 0.7 * smooth(((block * 32 / RATE) % 0.5) / 0.3) for block in range(blocks_in(count))]
    pad = to_rms([gained(lowpass(side, 2400), pump) for side in pad], -26)
    strings = to_rms([lowpass(side, 3200) for side in strings], -27)
    bass, guitar = to_peak(bass, -15), to_peak(guitar, -15)

    send = summed(mono(*claps), scaled(mono(*guitar), 0.5), scaled(mono(*strings), 0.6))
    wet = room(send, ring=1.3, size=0.85, damp=0.35)
    return led(mixed(drums, hats, claps, bass, guitar, pad, strings, [scaled(side, 0.22) for side in wet]))


STAR = ((1.0, 1.0, 2.0), (2.0, 0.1, 0.8), (3.0, 0.05, 0.4))


def starlight():
    """Starlight: 33 s. The show's lights twinkle when they like, about once in 1.3 seconds, and so do these.

    Single high notes, pure and soft, each from another place between left and right, each fading as slowly
    as the light it stands for; some have a fainter one a fifth above them a moment later. They are picked
    from five notes that cannot clash (D flat, E flat, F, A flat, B flat). Far below, a still, quiet chord:
    the night itself. Everything rings in a very large room. The turn is put where the notes have rung
    down the furthest."""
    seconds = 33
    count, hold = samples(seconds), 32
    rng = random.Random(2109)
    names = ("Eb5", "F5", "Ab5", "Bb5", "Db6", "Eb6", "F6", "Ab6")
    stars, before = stem(count), None
    for number in range(26):
        name = picked(rng, [name for name in names if name != before])
        before = name
        at = number * seconds / 26 + between(rng, -0.4, 0.4)
        pan, strength = between(rng, -0.9, 0.9), between(rng, 0.45, 1.0)
        place(stars[0], stars[1], samples(at), struck(pitch(name), 2.6, STAR, attack=0.03), pan, strength)
        if rng.random() < 0.3:
            place(stars[0], stars[1], samples(at + 0.16), struck(pitch(name) * 1.5, 1.6, STAR, attack=0.02), -0.5 * pan, 0.4 * strength)
    stars = to_peak(stars, -12)

    night = stem(count)
    for number, (name, strength, cycles, drift) in enumerate((("Db3", 1.0, 1, (1, -1)), ("Ab3", 0.8, 2, (-1, 2)), ("F4", 0.4, 3, (2, -1)))):
        for side, tone in enumerate(held((1.0, 0.18), pitch(name), seconds, count, drift, 0.2 * number)):
            add(night[side], 0, gained(tone, [0.4 + 0.6 * v for v in slow(count, cycles, 0.3 * number + 0.25 * side, hold)], hold), strength)
    night = to_rms(night, -33)

    wet = room(summed(mono(*stars), scaled(mono(*night), 0.2)), ring=5.0, size=1.7, damp=0.3, away=0.03)
    return rested(mixed(stars, night, [scaled(side, 0.5) for side in wet]))


def fireworks():
    """Fireworks: 30 s. The show bursts at random; this is a display of ten rockets, some large, some small.

    For the larger ones the hiss of the rocket as it climbs; then the burst, a deep thump with a rush of
    noise that is heard a little late and rounded, as from far away, and comes back once from the houses; and
    then the crackle of its stars as they fall, thinning out. Each burst is somewhere else between left and
    right. Under it all, very quietly, the night air."""
    seconds = 30
    count = samples(seconds)
    rng = random.Random(2110)
    bursts = [(1.2, 1.0, -0.4, True), (4.9, 0.6, 0.5, False), (7.6, 0.85, 0.1, True), (11.5, 0.55, -0.7, False), (13.4, 1.0, 0.35, True),
              (17.3, 0.7, -0.2, False), (19.6, 0.9, 0.6, True), (23.0, 0.6, -0.5, False), (25.4, 1.0, 0.0, True), (28.3, 0.5, 0.7, False)]
    rockets, booms, stars = stem(count), stem(count), stem(count)
    for at, size, pan, climbing in bursts:
        if climbing:
            length = samples(1.1)
            path = [500 + 2200 * (block / blocks_in(length)) ** 2 for block in range(blocks_in(length))]
            hiss = swept(noise(length, rng), path, q=6.0, loop=False)
            hiss = [value * (index / length) ** 1.5 for index, value in enumerate(hiss)]
            place(rockets[0], rockets[1], samples(at - 1.15), shaped(hiss, 0.1, 0.06), 0.5 * pan, size)
        thump = kick(low=75.0, high=180.0, drop=0.05, ring=0.26, seconds=1.2)
        rush = lowpass(noise(samples(1.2), rng), 900 + 900 * size, loop=False)
        rush = [value * math.exp(-index / (0.3 * RATE)) for index, value in enumerate(rush)]
        boom = shaped(summed(scaled(thump, 0.5), scaled(rush, 0.9 / peak(rush))), 0.005, 0.3)
        place(booms[0], booms[1], samples(at), boom, 0.6 * pan, size)
        falling_for = 1.2 + 0.8 * size
        sparks = silence(samples(falling_for + 0.3))
        for _ in range(int(260 * size)):
            when = 0.12 + (rng.random() ** 1.6) * falling_for
            sparks[samples(when)] += (rng.random() ** 2) * (1 - when / (falling_for + 0.3)) * (1 if rng.random() < 0.5 else -1)
        sparks = lowpass(bandpass(sparks, 3600, q=0.8, loop=False), 7500, loop=False)
        place(stars[0], stars[1], samples(at), sparks, pan, size)
    booms = echoes(*to_peak([highpass(side, 55) for side in booms], -12), seconds=0.41, feedback=0.25, level=0.25)
    rockets, stars = to_peak(rockets, -21), to_peak(stars, -12)
    air = to_rms([lowpass(pink(count, rng), 600) for _ in range(2)], -45)

    wet = room(summed(mono(*booms), scaled(mono(*stars), 0.5), scaled(mono(*rockets), 0.5)), ring=2.8, size=1.6, damp=0.45, away=0.04)
    return mixed(rockets, booms, stars, air, [scaled(side, 0.4) for side in wet])


def moved(part, start, end):
    """A part that travels from one place between left and right to another while it sounds."""
    count = len(part)
    angles = [(start + (end - start) * index / count + 1) * math.pi / 4 for index in range(count)]
    return [value * math.cos(angle) for value, angle in zip(part, angles)], [value * math.sin(angle) for value, angle in zip(part, angles)]


def lava():
    """Lava Lamp: 36 s, forty of the show's steps of 0.9 seconds.

    Slow, round tones that glide from one note to another as a blob rises or sinks in the lamp, each taking
    four or five seconds over it, swelling and thinning as it goes and drifting a little to one side. Now
    and then the soft "bloop" of a bubble. Under them a warm chord (D, A, F sharp, B) that glows and dims and
    lasts the whole loop. Every glide begins and ends on a note of that chord's scale, so two blobs never
    clash."""
    seconds = 36
    count, hold = samples(seconds), 32
    rng = random.Random(2111)
    glow = stem(count)
    for number, (name, strength, cycles, drift) in enumerate((("D2", 0.8, 1, (1, -1)), ("A2", 0.9, 2, (-1, 2)), ("F#3", 0.6, 3, (2, -1)),
                                                              ("B3", 0.4, 2, (-2, 1)))):
        for side, tone in enumerate(held((1.0, 0.5, 0.3, 0.15, 0.08), pitch(name), seconds, count, drift, 0.17 * number)):
            add(glow[side], 0, gained(tone, [0.4 + 0.6 * v for v in slow(count, cycles, 0.21 * number + 0.3 * side, hold)], hold), strength)
    glow = to_rms([lowpass(side, 1500) for side in glow], -28)

    glides = [(0.5, "A2", "D3", 4.6, -0.6, -0.1), (3.2, "F#3", "A3", 4.0, 0.5, 0.2), (6.8, "D3", "B2", 5.0, 0.0, -0.5),
              (9.9, "E3", "A3", 4.4, 0.6, 0.1), (13.0, "B2", "F#3", 5.2, -0.4, 0.3), (16.4, "A3", "D4", 3.8, 0.2, 0.7),
              (19.0, "F#3", "D3", 4.8, -0.7, -0.2), (22.3, "D3", "A3", 5.0, 0.4, -0.1), (25.6, "E3", "B3", 4.2, -0.2, -0.6),
              (28.6, "A3", "F#3", 4.6, 0.6, 0.2), (31.8, "B2", "E3", 5.0, -0.5, 0.0), (34.0, "D4", "A3", 4.0, 0.1, 0.5)]
    blobs = stem(count)
    for number, (at, first, last, length, start, end) in enumerate(glides):
        size = samples(length)
        low, high = pitch(first) * (2 - number % 2), pitch(last) * (2 - number % 2)     # every other one an octave up
        frequencies = [low * (high / low) ** smooth(index / size) for index in range(size)]
        levels = [math.sin(math.pi * index / size) ** 1.5 * (1 + 0.1 * math.sin(TAU * 2.3 * index / RATE)) for index in range(size)]
        left, right = moved(sung(frequencies, levels, harmonics=(1.0, 0.45, 0.25, 0.12, 0.06)), start, end)
        add(blobs[0], samples(at), left)
        add(blobs[1], samples(at), right)
    blobs = to_peak(blobs, -13)

    bubbles = stem(count)
    for _ in range(18):
        base = between(rng, 300, 600)
        bloop = shaped(chirp(base, base * 2.2, 0.08, bend=0.6), 0.006, 0.04)
        place(bubbles[0], bubbles[1], int(rng.random() * count), bloop, between(rng, -0.8, 0.8), between(rng, 0.4, 1.0))
    bubbles = to_peak(bubbles, -18)

    wet = room(summed(mono(*blobs), mono(*bubbles)), ring=2.2, damp=0.45)
    return mixed(glow, blobs, bubbles, [scaled(side, 0.3) for side in wet])


BOWL = ((1.0, 1.0, 9.0), (2.71, 0.5, 6.0), (5.2, 0.22, 3.2), (8.4, 0.07, 1.5))


def bowl(frequency, seconds):
    """A singing bowl: each of its tones is really two, a hair apart, so that it swells and sinks slowly while
    it rings."""
    one = struck(frequency, seconds, BOWL, attack=0.012)
    other = struck(frequency * 1.0028, seconds, tuple((ratio * 1.0009, strength, ring) for ratio, strength, ring in BOWL), attack=0.012)
    return [0.6 * a + 0.4 * b for a, b in zip(one, other)]


def zen():
    """Zen Breath: 31.8 s, three of the show's breaths: in for 4.3 seconds, out for 6.3.

    A soft chord that comes up from nothing as the lights swell and opens as it does, then sinks back to
    nothing for the longer way out. At the top of each breath, where breathing in turns to breathing out, a
    singing bowl is touched and rings down through the breath out. Three breaths, three chords (D, B minor,
    G), and two bowls, the smaller one for the middle breath. The turn is at the bottom of a breath."""
    breath, top = 10.6, 4.3
    one, hold = samples(breath), 32
    count = 3 * one
    chords = (("D3", "A3", "E4", "F#4"), ("B2", "F#3", "D4", "E4"), ("G2", "D3", "B3", "D4"))

    def level_at(t):
        return smooth(t / top) if t < top else 1.0 - smooth((t - top) / (breath - top))

    levels = [level_at(block * hold / RATE) for block in range(blocks_in(one, hold))]
    pad, bowls = stem(count), stem(count)
    for number, chord in enumerate(chords):
        for index, name in enumerate(chord):
            for side, tone in enumerate(detuned(falling(8, 1.4), pitch(name), one, cents=4.0)):
                add(pad[side], number * one, gained(tone, levels, hold), (1.0, 0.8, 0.7, 0.6)[index])
        ring = bowl(pitch("E4" if number == 1 else "A3"), 9.5)
        place(bowls[0], bowls[1], number * one + samples(top), ring, 0.2 if number == 1 else -0.15, 0.7 if number == 1 else 1.0)
    opening = [600 + 2400 * level for level in levels] * 3
    pad = to_rms([swept(side, opening, q=0.8, kind="low", hold=hold) for side in pad], -24)
    bowls = to_peak(bowls, -13)

    wet = room(summed(mono(*bowls), scaled(mono(*pad), 0.4)), ring=3.2, size=1.3, damp=0.4)
    return mixed(pad, bowls, [scaled(side, 0.35) for side in wet])


HANDPAN = ((1.0, 1.0, 2.4), (2.0, 0.55, 1.6), (3.0, 0.35, 1.1), (4.0, 0.1, 0.6), (5.02, 0.06, 0.3))


def yoga():
    """Yoga: 40 s, four phrases of ten seconds, two for each rise and fall of the show's brightness.

    A hand-played steel drum of the kind that looks like a lens (a handpan), in D minor: nine or so notes to a
    phrase, a second apart or half a second, always starting from the low D in its middle and never in a
    hurry. Each note carries its octave and the fifth above that, which is what gives the instrument its
    voice. Under it D and A are held, very quietly, for the whole loop."""
    seconds = 40
    count, hold = samples(seconds), 32
    rng = random.Random(2113)
    phrases = [(("D3", 0), ("A3", 1), ("D4", 2), ("F4", 3), ("E4", 3.5), ("C4", 5), ("A3", 6), ("Bb3", 7), ("A3", 8.5)),
               (("D3", 0), ("A3", 1), ("C4", 2), ("E4", 3), ("G4", 4), ("F4", 5), ("E4", 5.5), ("D4", 7), ("A3", 8)),
               (("D3", 0), ("Bb3", 1), ("D4", 2), ("F4", 3), ("A4", 4), ("G4", 5), ("F4", 6), ("E4", 6.5), ("C4", 8)),
               (("D3", 0), ("A3", 1), ("D4", 2), ("E4", 3), ("F4", 3.5), ("D4", 5), ("C4", 6), ("A3", 7), ("D3", 8.5))]
    places = {"D3": 0.0, "A3": -0.3, "Bb3": 0.3, "C4": -0.45, "D4": 0.45, "E4": -0.55, "F4": 0.55, "G4": -0.65, "A4": 0.65}
    pan_ = stem(count)
    for number, phrase in enumerate(phrases):
        for name, beat in phrase:
            at = 10 * number + beat + between(rng, -0.015, 0.015)
            note = struck(pitch(name), 3.4, HANDPAN, attack=0.006)
            strength = (0.9 if beat == 0 else 0.65 if beat % 1 else 0.8) * between(rng, 0.9, 1.0)
            place(pan_[0], pan_[1], samples(at), note, places[name], strength)
    pan_ = to_peak(pan_, -11)

    ground = stem(count)
    for number, (name, strength, cycles, drift) in enumerate((("D2", 0.8, 2, (1, -1)), ("A2", 1.0, 1, (-1, 2)), ("D3", 0.6, 3, (2, -1)))):
        for side, tone in enumerate(held((1.0, 0.3, 0.1), pitch(name), seconds, count, drift, 0.15 * number)):
            add(ground[side], 0, gained(tone, [0.5 + 0.5 * v for v in slow(count, cycles, 0.2 * number + 0.3 * side, hold)], hold), strength)
    ground = to_rms(ground, -31)

    wet = room(summed(mono(*pan_), scaled(mono(*ground), 0.2)), ring=3.0, size=1.2, damp=0.4)
    return led(mixed(pan_, ground, [scaled(side, 0.33) for side in wet]), 0.2)


def meditation():
    """Meditation: 36 s. Nothing in the show keeps time, and nothing here starts or stops.

    One low note with its fifth (D and A), rich in overtones, and two narrow filters that wander slowly up and
    down through those overtones and bring out now one, now another: the way a voice sounds that sings one
    note and shapes the mouth around it. The two sides wander a little apart. The note lasts the whole loop
    and makes a whole number of waves in it, so there is no turn to hear."""
    seconds = 36
    count, hold = samples(seconds), 32
    blocks = blocks_in(count, hold)
    rich = falling(20, 1.0)
    low_note, fifth = held(rich, pitch("D2"), seconds, count, (1, -1)), held(rich, pitch("A2"), seconds, count, (-1, 2), 0.4)
    sides = []
    for side in range(2):
        tone = [a + 0.6 * b for a, b in zip(low_note[side], fifth[side])]
        first = [520 + 260 * math.sin(TAU * (2 * block / blocks + 0.05 * side)) for block in range(blocks)]
        second = [1250 + 500 * math.sin(TAU * (3 * block / blocks + 0.4 + 0.07 * side)) for block in range(blocks)]
        sides.append(summed(scaled(lowpass(tone, 320), 0.3), swept(tone, first, q=6.0, hold=hold),
                            scaled(swept(tone, second, q=8.0, hold=hold), 0.7)))
    sides = to_rms(sides, -24)
    wet = room(mono(*sides), ring=3.0, size=1.4, damp=0.5)
    return mixed(sides, [scaled(side, 0.25) for side in wet])


def cymbal(rng):
    """A cymbal hit once and left to ring: noise from the top of the range, dying away over a second."""
    count = samples(1.6)
    wash = [value * math.exp(-index / (0.45 * RATE)) for index, value in enumerate(noise(count, rng))]
    return shaped(lowpass(highpass(wash, 3500, loop=False), 9500, loop=False), 0.001, 0.3)


def rock():
    """Rock: 27.52 s, sixteen bars at the show's 430 milliseconds a beat (about 140 beats a minute).

    Two guitars, one on each side, playing the same thing as two players would, not quite alike: three open
    chords of a root and its fifth in every bar, with short muted strokes between them. Each guitar is a set
    of plucked strings pushed hard into a curve that flattens the peaks, as an overdriven amplifier does, and
    then through a filter that takes the edge off, as its loudspeaker does. A bass doubles the roots; a drum
    kit plays the plain beat with the snare on the second and fourth, a cymbal every four bars and a roll of
    the snare into the turn. E, E, G, A; E, E, C, D; and the same again with a longer way back."""
    beat, eighth, bar = 0.43, 0.215, 1.72
    count = samples(16 * bar)
    rng = random.Random(2115)
    roots = ("E2", "E2", "G2", "A2", "E2", "E2", "C3", "D3", "E2", "E2", "G2", "A2", "C3", "C3", "D3", "D3")
    guitars = []
    for player in range(2):
        dry = silence(count)
        for number, root in enumerate(roots):
            frequency = pitch(root)
            for stroke in range(7):
                at = samples(number * bar + stroke * eighth) + int(rng.random() * 150)
                if stroke in (0, 3, 6):                                          # open, and the last one rings on
                    length = (2 if stroke == 6 else 1) * eighth + 0.03
                    for ratio, strength in ((1.0, 1.0), (1.5, 0.8), (2.0, 0.6)):
                        add(dry, at, pluck(frequency * ratio, length, rng, ring=1.6, bright=0.6), strength)
                else:
                    for ratio, strength in ((1.0, 0.8), (1.5, 0.5)):
                        add(dry, at, pluck(frequency * ratio, 0.16, rng, ring=0.25, bright=0.35), strength)
        driven = [math.tanh(2.8 * value) for value in dry]
        guitars.append(lowpass(lowpass(highpass(driven, 110), 3400), 4200, q=0.6))
    left, right = to_rms(guitars, -20)
    guitars = [[0.92 * a + 0.39 * b for a, b in zip(left, right)], [0.39 * a + 0.92 * b for a, b in zip(left, right)]]

    bass, drums, snares, hats, crashes = (stem(count) for _ in range(5))
    drum = kick(low=48.0, high=150.0, drop=0.028, ring=0.15, beater=0.5)
    for number, root in enumerate(roots):
        start = number * bar
        for stroke in range(8):
            note = lowpass(voice(falling(8), pitch(root), samples(0.2)), 600, loop=False)
            place(bass[0], bass[1], samples(start + stroke * eighth), shaped(note, 0.004, 0.05), 0.0, 1.0 if stroke in (0, 3, 6) else 0.75)
            place(hats[0], hats[1], samples(start + stroke * eighth), tick_of_noise(rng, 0.06, 0.016, 6500, 10500), 0.3,
                  1.0 if stroke % 2 == 0 else 0.55)
        for stroke in (0, 3, 4):
            place(drums[0], drums[1], samples(start + stroke * eighth), drum)
        for stroke in (2, 6):
            place(snares[0], snares[1], samples(start + stroke * eighth), snare(rng), -0.05)
        if number % 4 == 0:
            place(crashes[0], crashes[1], samples(start), cymbal(rng), -0.3)
    for index in range(6):                                                       # the roll into the turn
        place(snares[0], snares[1], samples(15 * bar + 5 * eighth + index * eighth / 2), snare(rng), -0.05 + 0.1 * index, 0.45 + 0.09 * index)
    drums, snares, hats, crashes = to_peak(drums, -9), to_peak(snares, -10), to_peak(hats, -20), to_peak(crashes, -15)
    bass = to_peak(bass, -13)

    wet = room(summed(mono(*snares), scaled(mono(*guitars), 0.35)), ring=1.0, size=0.9, damp=0.4)
    return led(mixed(guitars, bass, drums, snares, hats, crashes, [scaled(side, 0.2) for side in wet]))


def gratitude():
    """Gratitude: 36 s, fifteen of the show's steps of 2.4 seconds.

    Notes that bloom as the show's lights do: each swells for 1.2 seconds, the time a light takes to come up,
    and settles for 3.2, the time it takes to sink back, two notes together a third or a sixth apart, one
    bloom every 3.6 seconds from another place. They make a slow tune in D flat major over a golden chord
    that lasts the whole loop, and three times a harp runs softly up that chord."""
    seconds = 36
    count, hold = samples(seconds), 32
    rng = random.Random(2116)
    gold = stem(count)
    for number, (name, strength, cycles, drift) in enumerate((("Db3", 1.0, 1, (1, -1)), ("Ab3", 0.9, 2, (-1, 2)), ("F4", 0.6, 3, (2, -1)),
                                                              ("Eb4", 0.3, 2, (-2, 1)))):
        for side, tone in enumerate(held(falling(6, 1.7), pitch(name), seconds, count, drift, 0.14 * number)):
            add(gold[side], 0, gained(tone, [0.55 + 0.45 * v for v in slow(count, cycles, 0.22 * number + 0.3 * side, hold)], hold), strength)
    gold = to_rms([lowpass(side, 1200) for side in gold], -28)

    up, down = samples(1.2), samples(3.2)
    swell = rise(up) + rise(down)[::-1]
    pairs = (("F4", "Ab4"), ("Ab4", "Db5"), ("Bb4", "Db5"), ("Ab4", "Eb5"), ("Db5", "F5"), ("Ab4", "Db5"), ("C5", "Eb5"), ("Bb4", "F5"),
             ("Ab4", "C5"), ("F4", "Db5"))
    blooms = stem(count)
    for number, pair in enumerate(pairs):
        pan = (-0.5, 0.4, -0.15, 0.6, -0.6, 0.2, 0.5, -0.35, 0.1, -0.2)[number]
        for name, strength in zip(pair, (0.8, 1.0)):
            for side, tone in enumerate(detuned((1.0, 0.35, 0.12, 0.05), pitch(name), up + down, cents=3.0)):
                place(blooms[0], blooms[1], samples(1.2 + 3.6 * number), times(tone, swell), pan + (0.25 if side else -0.25), strength)
    blooms = to_peak(blooms, -13)

    harp = stem(count)
    for at, notes in ((0.4, ("Db4", "F4", "Ab4", "Db5", "Eb5", "F5")), (12.4, ("Ab3", "Db4", "F4", "Ab4", "C5", "Eb5")),
                      (24.4, ("F3", "Ab3", "Db4", "F4", "Ab4", "Db5"))):
        for index, name in enumerate(notes):
            note = pluck(pitch(name), 3.5, rng, ring=2.6, bright=0.3)
            place(harp[0], harp[1], samples(at + 0.13 * index), note, -0.4 + 0.16 * index, 0.7 + 0.06 * index)
    harp = to_peak(harp, -17)

    wet = room(summed(mono(*blooms), mono(*harp), scaled(mono(*gold), 0.2)), ring=3.0, size=1.2, damp=0.35)
    return mixed(gold, blooms, harp, [scaled(side, 0.35) for side in wet])


# name of the show's file: seconds, how it is made, what LAME is asked for (-V 0 is the finest and 9 the
# smallest; --abr gives a sound that is mostly noise a size that can be told beforehand)
COMMUNITY = {
    "autumn-leaves": (48.0, autumn_leaves, ("-V", "5")),
    "box-breathing": (32.0, box_breathing, ("-V", "4")),
    "candlelit-table": (33.0, candlelit_table, ("-V", "4")),
    "dance-floor": (32.0, dance_floor, ("-V", "4")),
    "deep-work": (45.0, deep_work, ("-V", "5")),
    "forest-walk": (35.0, forest_walk, ("-V", "4")),
    "moonlit-room": (36.0, moonlit_room, ("-V", "2")),
    "neon-alley": (38.4, neon_alley, ("-V", "4")),
    "pumpkin-night": (32.0, pumpkin_night, ("-V", "4")),
    "sorbet": (24.0, sorbet, ("-V", "4")),
    "sparklers": (28.8, sparklers, ("--abr", "128")),
    "winter-lights": (40.0, winter_lights, ("-V", "4")),
}

# id of the built-in show, in the catalogue's order: seconds, how it is made, what LAME is asked for, and the
# line sounds/builtin/sounds.json says about it. Live Sound has none: it listens, and would hear itself.
BUILTIN = {
    "aurora": (36.0, aurora, ("-V", "6"),
               "A high, glassy chord whose notes swell and sink one by one, a veil of air drifting above it, and a clear far note now and then."),
    "sunset": (32.0, sunset, ("-V", "3"),
               "An electric piano rolling four warm chords, eight seconds each, with the first crickets of the evening far off."),
    "ocean": (27.0, ocean, ("--abr", "128"),
              "Three waves on a beach, nine seconds each: the surge, the break, and the long hiss of foam drawing back."),
    "rainbow": (24.0, rainbow, ("-V", "3"),
                "A toy piano running up and down a chord, each bar a fifth above the last, once round all twelve keys."),
    "campfire": (28.0, campfire, ("--abr", "128"),
                 "A wood fire: the low roar of the flames, a fine crackle that comes in fits, sharp snaps and a log that settles."),
    "thunder": (32.0, thunder, ("--abr", "128"),
                "Steady rain and two rolls of distant thunder, the second one nearer."),
    "running-dot": (28.56, running_dot, ("-V", "4"),
                    "One note for each step of the dot, up eight notes from left to right and back, each leaving a trail of echoes."),
    "disco": (32.0, disco, ("-V", "6"),
              "A 1970s dance beat at 120 a minute: drum, open hi-hat, claps, a bass that jumps octaves, a muted guitar and, the second time round, strings."),
    "starlight": (33.0, starlight, ("-V", "4"),
                  "Single soft, high notes that twinkle from place to place and fade slowly over a still, quiet chord."),
    "fireworks": (30.0, fireworks, ("--abr", "112"),
                  "A distant display of ten rockets: the hiss of the climb, the deep burst with its echo, and the crackle of falling stars."),
    "lava": (36.0, lava, ("-V", "2"),
             "Slow, round tones that glide up or down like blobs in the lamp, a bubble now and then, over a warm chord that glows and dims."),
    "zen": (31.8, zen, ("-V", "2"),
            "Three breaths, in for 4.3 seconds and out for 6.3: a soft chord that rises and sinks, and a singing bowl at the top of each."),
    "yoga": (40.0, yoga, ("-V", "3"),
             "A handpan in D minor, slow and unhurried, four phrases of ten seconds over a held D and A."),
    "meditation": (36.0, meditation, ("-V", "5"),
                   "One low note and its fifth, with overtones that are slowly brought out one after another; nothing starts or stops."),
    "rock": (27.52, rock, ("-V", "5"),
             "Sixteen bars at the show's beat: two overdriven guitars, bass and a drum kit, with a roll of the snare into the turn."),
    "gratitude": (36.0, gratitude, ("-V", "3"),
                  "Warm notes that bloom for 1.2 seconds and settle for 3.2, as the show's lights do, over a golden chord, with a soft harp."),
}

SETS = {"community": (COMMUNITY, ROOT / "community/sounds"), "builtin": (BUILTIN, ROOT / "sounds/builtin")}
LISTED = ROOT / "sounds/builtin/sounds.json"
STRINGS = ROOT / "strings/strings.json"
SILENT = "sound"                                    # Live Sound


# ---------------------------------------------------------------------------------------------------------
# Making the files

def make(which, names):
    sounds, folder = SETS[which]
    lame = program("lame")
    folder.mkdir(parents=True, exist_ok=True)
    for name in names:
        seconds, sound, asked = sounds[name][:3]
        began = time.perf_counter()
        left, right = sound()
        if len(left) != samples(seconds) or len(right) != samples(seconds):
            raise SystemExit(f"{name}: {len(left)} samples were made where {samples(seconds)} are one turn")
        left, right, rounded = finished(left, right)
        turn = turn_of(left, right)
        with tempfile.TemporaryDirectory() as scratch:
            plain = Path(scratch) / f"{name}.wav"
            write_wav(plain, with_edges(left), with_edges(right), random.Random(sum(name.encode())))
            subprocess.run([lame, "--quiet", *asked, "-q", "0", "-m", "j", "--noreplaygain", str(plain), str(folder / f"{name}.mp3")],
                           check=True)
        skipping(folder / f"{name}.mp3", EDGE, EDGE)
        size = (folder / f"{name}.mp3").stat().st_size
        print(f"{name}: {seconds:g} s, {size} bytes, peak {decibels(max(peak(left), peak(right))):.1f} dBFS before encoding"
              + (f", {rounded:.2%} of it rounded off at the top" if rounded else "")
              + f"; at the turn, before encoding, a jump {turn['jump'] / turn['near']:.1f} and a bend {turn['bend'] / turn['bends']:.1f} "
              + f"times the usual ({time.perf_counter() - began:.0f} s to make)")
    if which == "builtin":
        LISTED.write_text(listing(), encoding="utf-8")
        print(f"wrote {LISTED.relative_to(ROOT)}")


def listing():
    """sounds/builtin/sounds.json as it has to be for the files that are there now."""
    folder, lines = SETS["builtin"][1], []
    for name, (seconds, _, _, about) in BUILTIN.items():
        path = folder / f"{name}.mp3"
        if path.exists():
            data = path.read_bytes()
            entry = {"id": name, "file": path.name, "seconds": seconds, "size": len(data), "sha256": hashlib.sha256(data).hexdigest(),
                     "about": about}
            lines.append("  " + json.dumps(entry, ensure_ascii=False, separators=(", ", ": ")))
    about = ("The sounds the built-in shows of Light of Huedot come with, one for each show but Live Sound, which listens and has "
             "none. Every one is made by tools/starter_sounds.py and loops without a seam; seconds is how long one turn of the loop "
             "lasts. Written by that tool: change it, not this file.")
    return "{\n \"about\": " + json.dumps(about, ensure_ascii=False) + ",\n \"sounds\": [\n" + ",\n".join(lines) + "\n ]\n}\n"


# ---------------------------------------------------------------------------------------------------------
# check: the list of the built-in shows' sounds and the files beside it. Nothing here needs LAME or FFmpeg.

def told(data):
    """How many samples of sound an MP3 that LAME wrote holds, by what its first frame says: the frames that
    follow, 1152 samples each, less what is to be skipped at the start and at the end. None when the file
    does not begin with such a frame."""
    mark = max(data.find(b"Xing", 0, 64), data.find(b"Info", 0, 64))
    if len(data) < 256 or data[0] != 0xFF or data[1] & 0xE6 != 0xE2 or mark < 0:
        return None
    flags = int.from_bytes(data[mark + 4:mark + 8], "big")
    at = mark + 8 + (4 if flags & 1 else 0) + (4 if flags & 2 else 0) + (100 if flags & 4 else 0) + (4 if flags & 8 else 0)
    if not flags & 1 or data[at:at + 4] != b"LAME":
        return None
    counts = int.from_bytes(data[at + 21:at + 24], "big")
    return int.from_bytes(data[mark + 8:mark + 12], "big") * 1152 - (counts >> 12) - (counts & 0xFFF)


def catalogue():
    """The ids of the built-in shows, from the texts every app shares: catalog.<id>.name, with _ where the id has -."""
    texts = json.loads(STRINGS.read_text(encoding="utf-8"))["strings"]
    return [key.split(".")[1].replace("_", "-") for key in texts if key.startswith("catalog.") and key.endswith(".name")]


def check():
    folder, faults = SETS["builtin"][1], []
    where = LISTED.relative_to(ROOT)
    try:
        text = LISTED.read_text(encoding="utf-8")
        entries = json.loads(text)["sounds"]
    except (OSError, ValueError, KeyError, TypeError) as error:
        raise SystemExit(f"{where} cannot be read as the list of sounds: {error}")
    wanted = [name for name in catalogue() if name != SILENT]
    listed = [entry.get("id") for entry in entries if isinstance(entry, dict)]
    if len(listed) != len(entries):
        faults.append(f"{where}: an entry is not an object")
    for name in wanted:
        if name not in listed:
            faults.append(f"{where}: the built-in show {name} has no sound")
    for name in listed:
        if name not in wanted:
            faults.append(f"{where}: {name} is not a built-in show that has a sound"
                          + (" (Live Sound listens, and must have none)" if name == SILENT else ""))
    if len(set(listed)) != len(listed):
        faults.append(f"{where}: a show is listed twice")
    elif not faults and listed != wanted:
        faults.append(f"{where}: the sounds are not in the order of the shows ({', '.join(wanted)})")
    for entry in entries:
        if not isinstance(entry, dict):
            continue
        name = entry.get("id")
        if sorted(entry) != ["about", "file", "id", "seconds", "sha256", "size"]:
            faults.append(f"{where}: {name} must have id, file, seconds, size, sha256 and about, and nothing else")
            continue
        if entry["file"] != f"{name}.mp3":
            faults.append(f"{where}: the file of {name} must be {name}.mp3, not {entry['file']}")
            continue
        if not isinstance(entry["about"], str) or not entry["about"].strip() or "\n" in entry["about"]:
            faults.append(f"{where}: {name} needs one line that says what the sound is")
        path = folder / entry["file"]
        if not path.is_file():
            faults.append(f"{path.relative_to(ROOT)} is listed and is not there")
            continue
        data = path.read_bytes()
        if len(data) != entry["size"]:
            faults.append(f"{path.relative_to(ROOT)} is {len(data)} bytes and the list says {entry['size']}")
        if hashlib.sha256(data).hexdigest() != entry["sha256"]:
            faults.append(f"{path.relative_to(ROOT)} is not the file the list has the SHA-256 of")
        length = told(data)
        if length is None:
            faults.append(f"{path.relative_to(ROOT)} is not an MP3 as this tool writes them")
        elif isinstance(entry["seconds"], bool) or not isinstance(entry["seconds"], (int, float)) or length != samples(entry["seconds"]):
            faults.append(f"{path.relative_to(ROOT)} lasts {length / RATE:g} s and the list says {entry['seconds']}")
    for path in sorted(folder.iterdir()):
        if path != LISTED and not path.name.startswith(".") and path.name not in [entry.get("file") for entry in entries if isinstance(entry, dict)]:
            faults.append(f"{path.relative_to(ROOT)} is not in the list")
    if not faults and text != listing():
        faults.append(f"{where} is not written as this tool writes it: run python3 tools/starter_sounds.py builtin")
    if faults:
        raise SystemExit("\n".join(faults))
    total = sum(entry["size"] for entry in entries)
    print(f"{len(entries)} sounds for the built-in shows, {total / 1e6:.1f} MB in all: each is the file {where} says it is, "
          f"and every show but Live Sound has one")


# ---------------------------------------------------------------------------------------------------------
# measure

def decoded(path):
    """The samples an MP3 holds, as a player hears them that skips what LAME says is not sound."""
    raw = subprocess.run([program("ffmpeg"), "-v", "error", "-i", str(path), "-f", "f32le", "-acodec", "pcm_f32le", "-ac", "2",
                          "-ar", str(RATE), "-"], check=True, capture_output=True).stdout
    values = array.array("f")
    values.frombytes(raw)
    if sys.byteorder == "big":
        values.byteswap()
    return list(values[0::2]), list(values[1::2])


def spectrum(part, size=4096):
    """The power in each octave, from Hann windows spread over the part."""
    window = [0.5 - 0.5 * math.cos(TAU * index / size) for index in range(size)]
    order = [int(format(index, f"0{size.bit_length() - 1}b")[::-1], 2) for index in range(size)]
    turns = [complex(math.cos(-TAU * index / size), math.sin(-TAU * index / size)) for index in range(size // 2)]
    power = [0.0] * (size // 2)
    starts = range(0, len(part) - size, max(size, (len(part) - size) // 160))
    for start in starts:
        values = [complex(part[start + index] * window[index]) for index in order]
        span = 1
        while span < size:
            stride = size // (2 * span)
            for low in range(0, size, 2 * span):
                for offset in range(span):
                    a, b = values[low + offset], values[low + offset + span] * turns[offset * stride]
                    values[low + offset], values[low + offset + span] = a + b, a - b
            span *= 2
        for index in range(size // 2):
            power[index] += values[index].real ** 2 + values[index].imag ** 2
    edges = [22.4 * 2 ** number for number in range(11)]            # octaves centred on 31.5 Hz … 16 kHz
    bands = [sum(power[index] for index in range(size // 2) if low <= index * RATE / size < high) for low, high in zip(edges, edges[1:])]
    total = sum(bands) or 1.0
    return [10 * math.log10(band / total) if band > 0 else -99.0 for band in bands]


def turn_of(left, right):
    """How the last sample leads into the first, beside how one sample leads into the next elsewhere."""
    near = RATE // 20
    jump = max(abs(left[0] - left[-1]), abs(right[0] - right[-1]))
    bend = max(abs(side[1] - 2 * side[0] + side[-1]) for side in (left, right))
    bend = max(bend, max(abs(side[0] - 2 * side[-1] + side[-2]) for side in (left, right)))
    steps, bends, around = [], [], []
    for side in (left, right):
        close = side[-near:] + side[:near]
        around += close
        steps += [b - a for a, b in zip(close, close[1:])]
        bends += [c - 2 * b + a for a, b, c in zip(close, close[1:], close[2:])]
    everywhere = [b - a for side in (left, right) for a, b in zip(side, side[1:])]
    return {"jump": jump, "near": rms(steps), "all": rms(everywhere), "bend": bend, "bends": rms(bends),
            "level": decibels(rms(around)) - decibels(math.sqrt((rms(left) ** 2 + rms(right) ** 2) / 2))}


def measure(which, names):
    sounds, folder = SETS[which]
    ffmpeg = program("ffmpeg")
    for name in names:
        seconds = sounds[name][0]
        path = folder / f"{name}.mp3"
        left, right = decoded(path)
        both = math.sqrt((rms(left) ** 2 + rms(right) ** 2) / 2)
        scan = subprocess.run([ffmpeg, "-nostats", "-hide_banner", "-i", str(path), "-af", "ebur128=peak=true", "-f", "null", "-"],
                              capture_output=True, text=True).stderr.split("Summary:")[-1]
        figures = {key: line.split(":")[1].split()[0] for key in ("I", "LRA", "Peak")
                   for line in scan.splitlines() if line.strip().startswith(key + ":")}
        turn = turn_of(left, right)
        same = sum(a * b for a, b in zip(left, right)) / (len(left) * rms(left) * rms(right))
        hop, losses = RATE * 2 // 5, []
        for at in range(0, len(left) - hop, hop):                # what is lost where both sides go into one speaker
            apart = sum(a * a + b * b for a, b in zip(left[at:at + hop], right[at:at + hop])) / 2
            added = sum((a + b) ** 2 for a, b in zip(left[at:at + hop], right[at:at + hop])) / 4
            if apart / hop > (both * gain_of(-20)) ** 2:
                losses.append(10 * math.log10(added / apart))
        print(f"{which}/{name}")
        print(f"  {len(left) / RATE:.3f} s ({len(left)} samples, {len(left) - samples(seconds):+d} against the {seconds:g} s made), "
              f"{path.stat().st_size} bytes, {path.stat().st_size * 8 / (len(left) / RATE) / 1000:.0f} kbit/s")
        print(f"  peak {decibels(max(peak(left), peak(right))):.2f} dBFS (between samples {figures.get('Peak', '?')}), "
              f"RMS {decibels(both):.1f} dBFS, loudness {loudness(left, right):.1f} LUFS (FFmpeg says {figures.get('I', '?')}), "
              f"offset {sum(left) / len(left):+.6f} and {sum(right) / len(right):+.6f}")
        print(f"  left and right alike by {same:.2f}; in one speaker it is {decibels(rms(mono(left, right)) / both):+.1f} dB, "
              f"and {min(losses):+.1f} dB in its worst 0.4 s")
        print(f"  the turn: a jump of {turn['jump']:.5f}, {turn['jump'] / turn['near']:.1f} times the usual step near it "
              f"({turn['near']:.5f}; {turn['all']:.5f} over the whole sound); a bend of {turn['bend']:.5f}, "
              f"{turn['bend'] / turn['bends']:.1f} times the usual; the sound is {turn['level']:+.1f} dB there against its average")
        print("  octaves 31 Hz to 16 kHz, dB of the whole: " + " ".join(f"{band:.0f}" for band in spectrum(mono(left, right))))


def named(which, names):
    sounds = SETS[which][0]
    unknown = [name for name in names if name not in sounds]
    if unknown:
        raise SystemExit(f"no sound of the {which} set is named {', '.join(unknown)}: there are {', '.join(sounds)}")
    return names or list(sounds)


def main(arguments):
    command, rest = (arguments[0] if arguments else ""), arguments[1:]
    if command in SETS:
        make(command, named(command, rest))
    elif command == "all" and not rest:
        for which in SETS:
            make(which, named(which, []))
    elif command == "measure" and rest and rest[0] in SETS:
        measure(rest[0], named(rest[0], rest[1:]))
    elif command == "measure" and not rest:
        for which in SETS:
            measure(which, named(which, []))
    elif command == "list" and not rest:
        for which, (sounds, folder) in SETS.items():
            print(f"{folder.relative_to(ROOT)}/")
            for name, entry in sounds.items():
                print(f"  {name}, {entry[0]:g} s. {' '.join(entry[1].__doc__.split(chr(10) + chr(10), 1)[1].split())}")
    elif command == "check" and not rest:
        check()
    else:
        raise SystemExit(__doc__)


if __name__ == "__main__":
    main(sys.argv[1:])
