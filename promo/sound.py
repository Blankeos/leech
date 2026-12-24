#!/usr/bin/env python3
"""Writes the promo's sound, placed on the film's own cues: a felted piano, low purring rolls on
whatever travels or fills, and round thumps (often in pairs, like a heartbeat) on whatever lands.

Everything is synthesised here from sines and noise. Nothing is sampled and no tune is borrowed.
    python3 promo/sound.py OUT.wav [HITS.json]
HITS.json, when asked for, lists when every thump was placed, for checking the mix against the picture.
"""
import json, math, random, re, struct, sys, wave
from pathlib import Path

RATE = 48000
CUES = json.loads(re.search(r"/\*cues\*/(.*?)/\*end\*/", (Path(__file__).parent / "index.html").read_text(), re.S).group(1))
N = int(CUES["length"] * RATE)
# Two buses, so the piano can step back a little under each thump.
music = [[0.0] * N, [0.0] * N]
drums = [[0.0] * N, [0.0] * N]
send = [0.0] * N
duck = [0.0] * N
hits = []
rng = random.Random(7)


def put(bus, at, samples, gain=1.0, pan=0.0, wet=0.25):
    """Adds mono `samples` starting at `at` seconds. pan is -1 (left) to 1 (right)."""
    start = int(at * RATE)
    gl, gr = gain * math.cos((pan + 1) * math.pi / 4), gain * math.sin((pan + 1) * math.pi / 4)
    left, right = bus
    for i, s in enumerate(samples):
        j = start + i
        if j < 0:
            continue
        if j >= N:
            break
        left[j] += s * gl
        right[j] += s * gr
        send[j] += s * gain * wet


def hz(midi):
    return 440.0 * 2 ** ((midi - 69) / 12)


def piano(midi, length=2.6):
    """A felted piano: a few stretched partials that die at different speeds, and a quiet hammer."""
    f, n = hz(midi), int(length * RATE)
    out = [0.0] * n
    bright = 0.9 if midi < 60 else 0.7
    for k in range(1, 9):
        fk = f * k * math.sqrt(1 + 0.0004 * k * k)
        if fk > 9000:
            break
        amp = 1.0 / k ** (1.5 if k > 1 else 1.0) * bright ** (k - 1)
        fall = 1.1 + 0.55 * k + midi / 60.0
        step, phase = 2 * math.pi * fk / RATE, rng.random() * 6.28
        drift = 2 * math.pi * (fk * 1.0015) / RATE
        for i in range(n):
            t = i / RATE
            e = amp * (0.75 * math.exp(-t * fall) + 0.25 * math.exp(-t * fall * 0.3))
            out[i] += e * (0.6 * math.sin(phase + step * i) + 0.4 * math.sin(phase * 1.7 + drift * i))
    low = 0.0
    for i in range(int(0.02 * RATE)):
        low += 0.12 * (rng.uniform(-1, 1) - low)
        out[i] += low * 0.5 * math.exp(-i / (0.004 * RATE))
    rise, tail = int(0.004 * RATE), int(0.25 * RATE)
    for i in range(rise):
        out[i] *= i / rise
    for i in range(tail):
        out[n - 1 - i] *= i / tail
    return out


def note(at, midi, gain=0.2, length=2.6):
    put(music, at, piano(midi, length), gain, pan=(midi - 66) / 40.0, wet=0.5)


def sweep(f0, f1, length, fall):
    """A sine that slides from f0 to f1 and dies away."""
    n, phase, out = int(length * RATE), 0.0, []
    for i in range(n):
        x = i / n
        phase += 2 * math.pi * (f0 * (f1 / f0) ** x) / RATE
        out.append(math.sin(phase) * math.exp(-i / (fall * RATE)) * min(1.0, i / 48.0))
    return out


def thump(at, gain=0.3, top=128.0, low=50.0, ring=0.2, pan=0.0):
    """Bmp. A round low hit: the pitch falls fast from `top` to `low`, a knock an octave or two up
    gives small speakers something to play, and a soft click marks the start."""
    n, out, phase = int((ring * 3.2 + 0.05) * RATE), [], 0.0
    for i in range(n):
        t = i / RATE
        f = low + (top - low) * math.exp(-t / 0.04)
        phase += 2 * math.pi * f / RATE
        body = math.sin(phase) * math.exp(-t / ring)
        knock = (0.5 * math.sin(2 * phase) + 0.34 * math.sin(3 * phase + 0.4) + 0.2 * math.sin(5 * phase)) * math.exp(-t / (ring * 0.42))
        out.append(math.tanh(1.6 * (body + knock)) * min(1.0, i / 40.0))
    last = 0.0
    for i in range(int(0.008 * RATE)):
        x = rng.uniform(-1, 1)
        out[i] += (x - last) * 0.22 * math.exp(-i / (0.002 * RATE))
        last = x
    put(drums, at, out, gain, pan, wet=0.08)
    hits.append((round(at, 4), round(gain, 3)))
    # The piano steps back for as long as the thump is loud.
    start, strength = int(at * RATE), min(1.0, gain / 0.3)
    for i in range(int(0.34 * RATE)):
        j = start + i
        if j >= N:
            break
        e = strength * math.exp(-i / (0.11 * RATE))
        if e > duck[j]:
            duck[j] = e


def pair(at, gain=0.24, gap=0.25, top=120.0):
    """Bmp bmp: a heartbeat, the second beat a little softer and lower."""
    thump(at, gain, top, 52.0, 0.16)
    thump(at + gap, gain * 0.78, top * 0.9, 48.0, 0.2)


def purr(at, length, f0, f1, r0, r1, gain=0.14, swell="rise", pan=0.0):
    """Bbrrr. A low buzzing roll: a rough tone sliding from f0 to f1, cut into flutters whose rate
    slides from r0 to r1 a second. `swell` is rise (into a hit), fall (away from one) or hump (going by)."""
    n, out, phase, beat = int(length * RATE), [], 0.0, 0.0
    for i in range(n):
        x = i / n
        f = f0 * (f1 / f0) ** x
        phase += 2 * math.pi * f / RATE
        beat += 2 * math.pi * (r0 * (r1 / r0) ** x) / RATE
        tone = sum(math.sin(k * phase + 0.3 * k) / k ** 0.9 for k in range(1, 9))
        flutter = (0.5 - 0.5 * math.cos(beat)) ** 1.6
        if swell == "rise":
            e = x ** 1.7 * min(1.0, (1 - x) * 60)
        elif swell == "fall":
            e = (1 - x) ** 1.5 * min(1.0, x * 80)
        else:
            e = math.sin(math.pi * x) ** 1.3
        out.append(math.tanh(0.9 * tone) * (0.12 + 0.88 * flutter) * e)
    put(drums, at, out, gain, pan, wet=0.2)


def pop(at, gain=0.2, pitch=1.0, pan=0.0):
    put(drums, at, sweep(560 * pitch, 190 * pitch, 0.12, 0.03), gain, pan, wet=0.2)


def plop(at, gain=0.2, pitch=1.0, pan=0.0):
    """Something small going into liquid: a bubble that rises, then a smaller one, over a soft splash."""
    put(drums, at, sweep(280 * pitch, 880 * pitch, 0.09, 0.035), gain, pan, wet=0.35)
    put(drums, at + 0.07, sweep(620 * pitch, 1500 * pitch, 0.07, 0.022), gain * 0.5, pan, wet=0.35)
    low, out = 0.0, []
    for i in range(int(0.2 * RATE)):
        low += 0.06 * (rng.uniform(-1, 1) - low)
        out.append(low * math.exp(-i / (0.05 * RATE)) * min(1.0, i / 200.0))
    put(drums, at, out, gain * 1.6, pan, wet=0.3)


def tick(at, gain=0.05, pan=0.0):
    last, out = 0.0, []
    for i in range(int(0.012 * RATE)):
        x = rng.uniform(-1, 1)
        out.append((x - last) * 0.5 * math.exp(-i / (0.0025 * RATE)))
        last = x
    put(drums, at, out, gain, pan, wet=0.15)


def whoosh(at, length=0.56, gain=0.2, lo=300.0, hi=2600.0):
    """Air going by: noise between two moving filters, swelling and falling away."""
    n, a, b, out = int(length * RATE), 0.0, 0.0, []
    for i in range(n):
        x = i / n
        cut = lo * (hi / lo) ** math.sin(math.pi * x)
        ka = 1 - math.exp(-2 * math.pi * cut / RATE)
        kb = 1 - math.exp(-2 * math.pi * cut * 0.35 / RATE)
        w = rng.uniform(-1, 1)
        a += ka * (w - a)
        b += kb * (w - b)
        out.append((a - b) * math.sin(math.pi * x) ** 2)
    put(drums, at, out, gain, 0.0, wet=0.3)


def pad(at, length, midis, gain):
    n = int(length * RATE)
    out = [0.0] * n
    for m in midis:
        step = 2 * math.pi * hz(m) / RATE
        for i in range(n):
            out[i] += math.sin(step * i) + 0.25 * math.sin(2 * step * i + 1.0)
    edge = int(1.2 * RATE)
    for i in range(n):
        out[i] *= min(1.0, i / edge, (n - i) / edge) * (0.85 + 0.15 * math.sin(i / RATE * 1.1))
    put(music, at, out, gain / len(midis), 0.0, wet=0.4)


def ticks(start, end, step, gain, lift=0.0):
    """Offbeat ticks from start to end, getting louder by `lift` across the stretch."""
    t, k = start, 0
    while t < end - 1e-6:
        tick(t, gain * (1 + lift * (t - start) / max(end - start, 1e-6)), pan=0.35 if k % 2 else -0.35)
        t += step
        k += 1


# ---- the score, on the film's cues. One beat is half a second; everything sits on it or its quarters. ----
c, sc, beat = CUES, CUES["scenes"], CUES["beat"]
pad(0.0, sc[2], [39, 46], 0.045)
pad(sc[2] - 0.6, sc[3] - sc[2] + 1.2, [34, 46], 0.045)
pad(sc[3] - 0.6, sc[4] - sc[3] + 1.2, [36, 48], 0.04)
pad(sc[4] - 0.6, sc[5] - sc[4] + 1.2, [32, 44], 0.04)
pad(sc[5] - 0.6, c["length"] - sc[5] + 0.6, [27, 39, 46], 0.055)
# Every curtain: a roll that climbs into it, air, and a thump as it closes.
for i, when in enumerate(sc[1:]):
    purr(when - 0.42, 0.42, 62, 118, 26, 58, 0.13)
    whoosh(when - 0.3, gain=0.09)
    thump(when, 0.27 if i < 4 else 0.2, 126, 50, 0.22)

# The logo: a drop lands and becomes it. Then a heartbeat under the name.
purr(c["land"] - 0.5, 0.5, 150, 70, 60, 30, 0.07, "rise")
thump(c["land"], 0.3, 132, 48, 0.24); plop(c["land"], 0.12, 0.7); note(c["land"], 51, 0.16); note(c["land"], 58, 0.12)
pop(c["logo"], 0.13); thump(c["logo"], 0.15, 150, 70, 0.1); note(c["logo"], 67, 0.17)
thump(c["name"], 0.22, 120, 52, 0.16); note(c["name"], 70, 0.18)
thump(c["tag"], 0.18, 108, 48, 0.2); note(c["tag"], 75, 0.13)
ticks(2.5, 3.3, beat / 2, 0.03, 0.8)
# Links into the vial: each one purrs in, plops, and lands with a thump a step higher.
pop(c["vial"], 0.12, 0.8); thump(c["vial"] + 0.0, 0.16, 140, 66, 0.1); note(c["vial"], 56, 0.15)
tick(c["paste"], 0.07)
ticks(c["vial"] + beat / 2, c["full"], beat, 0.035, 0.6)
for i, (start, midi) in enumerate(zip(c["cards"], [72, 75, 79])):
    hit, side = start + c["fall"], (-0.4 if i % 2 == 0 else 0.4)
    purr(start, 0.4, 150 + 20 * i, 80 + 10 * i, 46, 22, 0.09, "fall", side)
    purr(hit - 0.3, 0.3, 80 + 10 * i, 140 + 24 * i, 24, 52, 0.08, "rise", side * 0.5)
    plop(hit, 0.15, 1.0 + 0.12 * i, pan=side * 0.6); thump(hit, 0.2 + 0.02 * i, 118 + 14 * i, 54, 0.14); note(hit, midi, 0.17)
pair(c["full"], 0.2, beat / 2, 124)
note(c["full"], 84, 0.08); note(c["full"], 60, 0.12)
# The beam: the pulse arrives. A soft thump on every beat, ticks getting busier, and each surge
# purrs along the channel into a harder hit. Then everything stops for the last one.
pop(c["channel"], 0.12, 0.7); note(c["channel"], 46, 0.16); note(c["channel"], 53, 0.1)
first, last = c["surges"][0][0], c["surges"][-1][0]
t = c["flow"]
while t < last - 0.3:
    if all(abs(t - when) > 0.01 for when, _ in c["surges"]):
        thump(t, 0.1 + 0.02 * (t - c["flow"]), 104, 50, 0.1)
    t += beat
ticks(c["flow"] + beat / 2, first + 1.5, beat, 0.035)
ticks(first + 1.5 + beat / 4, last - 0.75, beat / 2, 0.04, 0.6)
for i, ((when, _), midi) in enumerate(zip(c["surges"], [62, 65, 70, 74, 77])):
    purr(when, 0.36, 74 + 9 * i, 128 + 16 * i, 30, 62, 0.11 + 0.012 * i, "hump")
    if i < 4:
        thump(when, 0.2 + 0.02 * i, 116 + 8 * i, 52, 0.15)
    note(when + 0.02, midi, 0.17)
purr(last - 0.75, 0.75, 58, 132, 16, 64, 0.15, "rise")
ticks(last - 0.75, last - 0.02, beat / 4, 0.035, 1.6)
thump(last, 0.33, 136, 46, 0.3); pop(last, 0.08, 1.4)
note(last + 0.02, 58, 0.14); note(last + 0.14, 82, 0.1); note(last + 0.26, 86, 0.07); tick(last + 0.25, 0.05)
# The window: the groove comes back, a heartbeat every two seconds with the beat in between.
note(c["window"], 48, 0.14); note(c["window"], 55, 0.12)
thump(c["window"], 0.2, 124, 50, 0.18)
note(c["many"], 75, 0.16)
t, k = c["many"], 0
while t < sc[4] - 0.6:
    if k % 4 == 0:
        pair(t, 0.2, beat / 2, 118)
    elif k % 2 == 0:
        thump(t, 0.13, 104, 50, 0.1)
    t += beat
    k += 1
ticks(c["many"] + beat / 2, sc[4] - 0.5, beat, 0.04)
purr(15.5, 0.5, 96, 68, 40, 20, 0.07, "hump", -0.4); purr(17.0, 0.5, 68, 100, 20, 44, 0.07, "hump", 0.4)
note(c["many"] + 1.0, 70, 0.11); note(c["many"] + 2.0, 67, 0.11); note(c["many"] + 3.0, 72, 0.1)
# The tiles: bmp, bmp, bmp, climbing, then one to seal it.
for i, (when, midi) in enumerate(zip(c["tiles"], [68, 72, 75])):
    pop(when, 0.11, 0.9 + 0.15 * i, pan=(i - 1) * 0.5); thump(when, 0.21, 112 + 18 * i, 54 + 4 * i, 0.12, pan=(i - 1) * 0.3); note(when, midi, 0.16)
thump(c["ready"], 0.25, 126, 48, 0.2); note(c["ready"], 80, 0.13); note(c["ready"], 56, 0.14)
for t in (20.0, 20.5, 21.0):
    thump(t, 0.12, 104, 50, 0.1)
ticks(19.75, 21.25, beat, 0.04)
# The end card: a held breath, a long roll up, and the biggest hit as the logo lands.
purr(sc[5] + 0.05, c["end_land"] - sc[5] - 0.05, 60, 150, 20, 70, 0.14, "rise")
thump(c["end_land"], 0.42, 140, 43, 0.38); thump(c["end_land"] + 0.012, 0.16, 240, 90, 0.09); pop(c["end_land"], 0.1, 0.7)
note(c["end_land"], 51, 0.17); note(c["end_land"], 58, 0.13); note(c["end_land"], 39, 0.14, 3.6)
pair(c["end_name"], 0.2, beat / 2, 116)
note(c["end_name"], 67, 0.16, 3.4); note(c["end_name"] + 0.06, 75, 0.14, 3.4)
tick(c["end_link"], 0.06); thump(c["end_link"], 0.14, 110, 52, 0.12); note(c["end_link"], 82, 0.11, 3.0)
note(c["end_link"] + 0.75, 63, 0.09, 2.6); note(c["end_link"] + 0.75, 79, 0.07, 2.6)
pair(c["end_link"] + 1.5, 0.1, beat / 2, 108)


# ---- a small room: four combs and two all-passes on what was sent ----
def comb(x, delay, feed, damp):
    buf, out, low, k = [0.0] * delay, [0.0] * len(x), 0.0, 0
    for i, s in enumerate(x):
        y = buf[k]
        low = y * (1 - damp) + low * damp
        buf[k] = s + low * feed
        out[i] = y
        k = k + 1 if k + 1 < delay else 0
    return out


def allpass(x, delay, feed=0.5):
    buf, out, k = [0.0] * delay, [0.0] * len(x), 0
    for i, s in enumerate(x):
        y = buf[k]
        buf[k] = s + y * feed
        out[i] = y - s * feed
        k = k + 1 if k + 1 < delay else 0
    return out


def room(x, spread):
    combs = [comb(x, d + spread, 0.8, 0.35) for d in (1687, 1931, 2203, 2473)]
    mixed = [(a + b + c_ + d) * 0.25 for a, b, c_, d in zip(*combs)]
    return allpass(allpass(mixed, 347 + spread), 113 + spread)


wet = [room(send, 0), room(send, 37)]
fade_from = int((c["length"] - 0.7) * RATE)
peak, pairs = 0.0, []
for i in range(N):
    back = 1.0 - 0.3 * duck[i]
    l = music[0][i] * back + drums[0][i] + 0.5 * wet[0][i]
    r = music[1][i] * back + drums[1][i] + 0.5 * wet[1][i]
    if i > fade_from:
        g = max(0.0, 1 - (i - fade_from) / (N - fade_from))
        l, r = l * g, r * g
    pairs.append((l, r))
    peak = max(peak, abs(l), abs(r))
# Lift it to a level that sits well in a feed. The curve rounds off the few highest peaks; the
# ceiling leaves room for what an encoder adds between samples.
drive, ceiling = 1.85 / peak, 0.8
frames = bytearray()
for l, r in pairs:
    frames += struct.pack("<hh", int(math.tanh(l * drive) * ceiling * 32767), int(math.tanh(r * drive) * ceiling * 32767))
with wave.open(sys.argv[1], "wb") as w:
    w.setnchannels(2); w.setsampwidth(2); w.setframerate(RATE); w.writeframes(bytes(frames))
if len(sys.argv) > 2:
    Path(sys.argv[2]).write_text(json.dumps(sorted(hits)))
