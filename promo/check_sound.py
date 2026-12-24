#!/usr/bin/env python3
"""Checks a mix against the thumps the score placed: is each one heard where it was put, and is it
still there on a small speaker (everything under 200 Hz taken away)?
    python3 promo/check_sound.py MIX.wav HITS.json
"""
import json, math, struct, sys, wave

w = wave.open(sys.argv[1]); rate, ch, n = w.getframerate(), w.getnchannels(), w.getnframes()
raw = struct.unpack("<%dh" % (n * ch), w.readframes(n))
mono = [sum(raw[i:i + ch]) / ch / 32768 for i in range(0, len(raw), ch)]
hits = json.load(open(sys.argv[2]))


def lowpass(x, cut, times=2):
    for _ in range(times):
        k, y, out = 1 - math.exp(-2 * math.pi * cut / rate), 0.0, []
        for s in x:
            y += k * (s - y)
            out.append(y)
        x = out
    return x


def envelope(x, hop):
    return [math.sqrt(sum(s * s for s in x[i:i + hop]) / hop) for i in range(0, len(x) - hop, hop)]


db = lambda v: 20 * math.log10(max(v, 1e-6))
hop = rate // 1000  # one millisecond
small = [a - b for a, b in zip(mono, lowpass(mono, 200, 3))]
for name, signal in (("full mix", mono), ("above 200 Hz only", small)):
    env = envelope(signal, hop)
    found, late = 0, []
    for at, gain in hits:
        i = int(at * 1000)
        before = max(sum(env[max(i - 40, 0):max(i - 8, 1)]) / 32, 1e-6)
        # The first millisecond after the cue that stands well clear of what came before.
        onset = next((j for j in range(max(i - 30, 0), min(i + 45, len(env))) if db(env[j]) - db(before) > 6), None)
        if onset is not None:
            found += 1
            late.append(onset - i)
    late.sort()
    print(f"{name}: {found} of {len(hits)} thumps stand out; onset against cue: median {late[len(late) // 2]} ms, worst {max(late, key=abs)} ms")
bands = {"under 150 Hz": lowpass(mono, 150), "150 to 400 Hz": None, "400 Hz to 2 kHz": None, "over 2 kHz": None}
l150, l400, l2k = lowpass(mono, 150), lowpass(mono, 400), lowpass(mono, 2000)
parts = {"under 150 Hz": l150, "150 to 400 Hz": [a - b for a, b in zip(l400, l150)], "400 Hz to 2 kHz": [a - b for a, b in zip(l2k, l400)], "over 2 kHz": [a - b for a, b in zip(mono, l2k)]}
print("level by band:", ", ".join(f"{k} {db(math.sqrt(sum(s * s for s in v) / len(v))):.1f} dB" for k, v in parts.items()))
