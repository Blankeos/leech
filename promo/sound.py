#!/usr/bin/env python3
"""Writes the promo's sound: soft piano notes and small sounds, placed on the film's own cues.

Everything is synthesised here from sines and noise. Nothing is sampled and no tune is borrowed.
    python3 promo/sound.py OUT.wav
"""
import json, math, random, re, struct, sys, wave
from pathlib import Path

RATE = 48000
CUES = json.loads(re.search(r"/\*cues\*/(.*?)/\*end\*/", (Path(__file__).parent / "index.html").read_text(), re.S).group(1))
N = int(CUES["length"] * RATE)
left, right, send = [0.0] * N, [0.0] * N, [0.0] * N
rng = random.Random(7)


def put(at, samples, gain=1.0, pan=0.0, wet=0.25):
    """Adds mono `samples` starting at `at` seconds. pan is -1 (left) to 1 (right)."""
    start = int(at * RATE)
    gl, gr = gain * math.cos((pan + 1) * math.pi / 4), gain * math.sin((pan + 1) * math.pi / 4)
    for i, s in enumerate(samples):
        j = start + i
        if j >= N:
            break
        left[j] += s * gl
        right[j] += s * gr
        send[j] += s * gain * wet


def hz(midi):
    return 440.0 * 2 ** ((midi - 69) / 12)


def piano(midi, length=2.6, soft=1.0):
    """A felted piano: a few stretched partials that die at different speeds, and a quiet hammer."""
    f, n = hz(midi), int(length * RATE)
    out = [0.0] * n
    bright = 0.9 if midi < 60 else 0.7
    for k in range(1, 9):
        fk = f * k * math.sqrt(1 + 0.0004 * k * k)
        if fk > 9000:
            break
        amp = soft / k ** (1.5 if k > 1 else 1.0) * bright ** (k - 1)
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
        out[i] += low * 0.5 * soft * math.exp(-i / (0.004 * RATE))
    rise, tail = int(0.004 * RATE), int(0.25 * RATE)
    for i in range(rise):
        out[i] *= i / rise
    for i in range(tail):
        out[n - 1 - i] *= i / tail
    return out


def note(at, midi, gain=0.2, length=2.6):
    put(at, piano(midi, length), gain, pan=(midi - 66) / 40.0, wet=0.5)


def sweep(f0, f1, length, fall):
    """A sine that slides from f0 to f1 and dies away."""
    n, phase, out = int(length * RATE), 0.0, []
    for i in range(n):
        x = i / n
        phase += 2 * math.pi * (f0 * (f1 / f0) ** x) / RATE
        out.append(math.sin(phase) * math.exp(-i / (fall * RATE)) * min(1.0, i / 48.0))
    return out


def pop(at, gain=0.2, pitch=1.0, pan=0.0):
    put(at, sweep(560 * pitch, 190 * pitch, 0.12, 0.03), gain, pan, wet=0.2)


def plop(at, gain=0.2, pitch=1.0, pan=0.0):
    """Something small going into liquid: a bubble that rises, then a smaller one, over a soft splash."""
    put(at, sweep(280 * pitch, 880 * pitch, 0.09, 0.035), gain, pan, wet=0.35)
    put(at + 0.07, sweep(620 * pitch, 1500 * pitch, 0.07, 0.022), gain * 0.5, pan, wet=0.35)
    low, out = 0.0, []
    for i in range(int(0.2 * RATE)):
        low += 0.06 * (rng.uniform(-1, 1) - low)
        out.append(low * math.exp(-i / (0.05 * RATE)) * min(1.0, i / 200.0))
    put(at, out, gain * 1.6, pan, wet=0.3)


def click(at, gain=0.1, pan=0.0):
    last, out = 0.0, []
    for i in range(int(0.012 * RATE)):
        x = rng.uniform(-1, 1)
        out.append((x - last) * 0.5 * math.exp(-i / (0.0025 * RATE)))
        last = x
    put(at, out, gain, pan, wet=0.15)


def thump(at, gain=0.3):
    put(at, sweep(95, 42, 0.3, 0.09), gain, 0.0, wet=0.1)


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
    put(at, out, gain, 0.0, wet=0.3)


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
    put(at, out, gain / len(midis), 0.0, wet=0.4)


# ---- the score, on the film's cues ----
c, sc = CUES, CUES["scenes"]
pad(0.0, sc[2], [39, 46], 0.05)
pad(sc[2] - 0.6, sc[3] - sc[2] + 1.2, [34, 46], 0.05)
pad(sc[3] - 0.6, sc[4] - sc[3] + 1.2, [36, 48], 0.045)
pad(sc[4] - 0.6, sc[5] - sc[4] + 1.2, [32, 44], 0.045)
pad(sc[5] - 0.6, c["length"] - sc[5] + 0.6, [27, 39, 46], 0.06)
for when in sc[1:]:
    whoosh(when - 0.3, gain=0.16)

# The logo: a drop lands and becomes it.
thump(c["land"], 0.22); plop(c["land"], 0.14, 0.7); note(c["land"], 51, 0.16); note(c["land"], 58, 0.12)
pop(c["logo"], 0.13); note(c["logo"], 67, 0.17)
note(c["name"], 70, 0.18)
note(c["tag"], 75, 0.13)
# Links into the vial, each a step higher.
pop(c["vial"], 0.12, 0.8); note(c["vial"], 56, 0.15)
click(c["paste"], 0.07)
for i, (start, midi) in enumerate(zip(c["cards"], [72, 75, 79])):
    hit = start + c["fall"]
    whoosh(start, 0.5, 0.05, 500, 3000)
    plop(hit, 0.17, 1.0 + 0.12 * i, pan=(-0.3 if i % 2 == 0 else 0.3)); note(hit, midi, 0.17)
note(c["full"] + 0.12, 84, 0.08); note(c["full"] + 0.12, 60, 0.12)
# The beam: every surge is a note, and the last one resolves.
pop(c["channel"], 0.12, 0.7); note(c["channel"], 46, 0.16); note(c["channel"], 53, 0.1)
for i, ((when, _), midi) in enumerate(zip(c["surges"], [62, 65, 70, 74, 77])):
    whoosh(when, 0.42, 0.07, 400, 1800 + 300 * i)
    note(when + 0.04, midi, 0.17)
last = c["surges"][-1][0]
note(last + 0.04, 58, 0.13); note(last + 0.16, 82, 0.1); note(last + 0.28, 86, 0.07); click(last + 0.3, 0.05)
# The window.
thump(c["window"], 0.14); note(c["window"], 48, 0.14); note(c["window"], 55, 0.12)
note(c["many"], 75, 0.16)
note(c["many"] + 1.2, 70, 0.11); note(c["many"] + 2.4, 67, 0.11); note(c["many"] + 3.3, 72, 0.09)
# The tiles.
for i, (when, midi) in enumerate(zip(c["tiles"], [68, 72, 75])):
    pop(when, 0.13, 0.9 + 0.15 * i, pan=(i - 1) * 0.5); note(when, midi, 0.16)
note(c["ready"], 80, 0.13); note(c["ready"], 56, 0.14)
# The end card.
thump(c["end_logo"] + 0.12, 0.2); pop(c["end_logo"] + 0.12, 0.1, 0.7); note(c["end_logo"] + 0.12, 51, 0.16); note(c["end_logo"] + 0.12, 58, 0.12)
note(c["end_name"], 39, 0.14, 3.4); note(c["end_name"], 67, 0.16, 3.4); note(c["end_name"] + 0.06, 75, 0.14, 3.4)
click(c["end_link"], 0.06); note(c["end_link"], 82, 0.11, 3.0)
note(c["end_link"] + 0.7, 63, 0.09, 2.6); note(c["end_link"] + 0.7, 79, 0.07, 2.6)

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


wl, wr = room(send, 0), room(send, 37)
fade_from = int((c["length"] - 0.7) * RATE)
frames = bytearray()
peak, pairs = 0.0, []
for i in range(N):
    l, r = left[i] + 0.55 * wl[i], right[i] + 0.55 * wr[i]
    if i > fade_from:
        g = max(0.0, 1 - (i - fade_from) / (N - fade_from))
        l, r = l * g, r * g
    pairs.append((l, r))
    peak = max(peak, abs(l), abs(r))
# Lift it to a level that sits well in a feed, rounding off anything that would clip.
drive = 0.62 / peak * 1.55
for l, r in pairs:
    l, r = math.tanh(l * drive) * 0.84, math.tanh(r * drive) * 0.84
    frames += struct.pack("<hh", int(l * 32767), int(r * 32767))
with wave.open(sys.argv[1], "wb") as w:
    w.setnchannels(2); w.setsampwidth(2); w.setframerate(RATE); w.writeframes(bytes(frames))
