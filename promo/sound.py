#!/usr/bin/env python3
"""Writes the promo's sound bed: a low drone, key ticks for the typing, a rush for each wipe,
a heartbeat under the logo, and a drip for each thing the queue does. Nothing is sampled."""
import math, random, struct, sys, wave

RATE, LENGTH = 44100, 26.0
N = int(RATE * LENGTH)
left, right = [0.0] * N, [0.0] * N
random.seed(7)

def add(at, samples, gain=1.0, pan=0.0):
    start = int(at * RATE)
    l, r = gain * (1 - max(0, pan)), gain * (1 + min(0, pan))
    for i, s in enumerate(samples):
        j = start + i
        if 0 <= j < N:
            left[j] += s * l
            right[j] += s * r

def tick():
    n = int(RATE * 0.03)
    return [(random.random() * 2 - 1) * math.exp(-i / (RATE * 0.004)) for i in range(n)]

def thump(freq=58.0, length=0.32):
    n = int(RATE * length)
    out, phase = [], 0.0
    for i in range(n):
        t = i / RATE
        phase += 2 * math.pi * (freq + 60 * math.exp(-t * 40)) / RATE
        out.append(math.sin(phase) * math.exp(-t * 11) * min(1, i / 60))
    return out

def drip(freq=880.0):
    n = int(RATE * 0.16)
    out, phase = [], 0.0
    for i in range(n):
        t = i / RATE
        phase += 2 * math.pi * (freq * (1 + 0.9 * math.exp(-t * 55))) / RATE
        out.append(math.sin(phase) * math.exp(-t * 26) * min(1, i / 40))
    return out

def rush(length=0.8):
    n = int(RATE * length)
    out, low = [], 0.0
    for i in range(n):
        x = i / n
        cut = 0.02 + 0.22 * math.sin(math.pi * x) ** 2
        low += cut * ((random.random() * 2 - 1) - low)
        out.append(low * math.sin(math.pi * x) ** 1.5 * 2.2)
    return out

# The bed: two low notes that breathe, a fifth apart, slightly detuned between the ears.
for i in range(N):
    t = i / RATE
    swell = 0.55 + 0.45 * math.sin(2 * math.pi * t / 8.7 - 1.2)
    fade = min(1, t / 1.5) * min(1, (LENGTH - t) / 2.0)
    a = math.sin(2 * math.pi * 55.0 * t) + 0.5 * math.sin(2 * math.pi * 82.4 * t) + 0.18 * math.sin(2 * math.pi * 164.8 * t)
    b = math.sin(2 * math.pi * 55.4 * t) + 0.5 * math.sin(2 * math.pi * 82.1 * t) + 0.18 * math.sin(2 * math.pi * 165.3 * t)
    left[i] += a * 0.085 * swell * fade
    right[i] += b * 0.085 * swell * fade

# Typing in the first scene: two lines at 26 letters a second.
for start, letters in ((0.25, 29), (1.5, 19)):
    for k in range(letters):
        add(start + k / 26, tick(), 0.16, random.uniform(-0.3, 0.3))
add(2.5, thump(90, 0.2), 0.5)

# A rush across each change of scene, and a thump as the new one lands.
for at in (4.0, 8.7, 17.5, 22.0):
    add(at - 0.4, rush(), 0.5)
    add(at + 0.3, thump(), 0.55)

# A heartbeat while the logo fills, at the open and on the end card.
for at in (4.6, 5.5, 22.5, 23.4):
    add(at, thump(52, 0.3), 0.6)
    add(at + 0.22, thump(46, 0.3), 0.42)

# A drip for each step of the queue. The film plays 1.3 times faster than its own clock.
for frame, pitch in ((170, 990), (190, 880), (235, 740), (245, 660), (262, 990), (330, 590), (380, 1175)):
    add(8.7 + (frame - 150) / 30 / 1.3, drip(pitch), 0.3, random.uniform(-0.4, 0.4))
add(19.75, drip(880), 0.3)

peak = max(max(abs(x) for x in left), max(abs(x) for x in right))
scale = 0.7 / peak
with wave.open(sys.argv[1], 'wb') as f:
    f.setnchannels(2); f.setsampwidth(2); f.setframerate(RATE)
    f.writeframes(b''.join(struct.pack('<hh', int(l * scale * 32767), int(r * scale * 32767)) for l, r in zip(left, right)))
print(sys.argv[1])
