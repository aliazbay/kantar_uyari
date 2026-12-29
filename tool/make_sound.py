#!/usr/bin/env python3
"""Generates the alert sound (a short two-tone truck horn, "honk-hooonk").

Output: sounds/kantar_korna.wav  (tool/patch_platforms.py copies it into Android's res/raw)
Usage: python3 tool/make_sound.py
Needs only the standard library.
"""
import math
import os
import struct
import wave

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
OUT = os.path.join(ROOT, "sounds", "kantar_korna.wav")
RATE = 22050

# Two notes at once, like an air horn: F4 + A4 (a major third, pleasant to the ear).
TONES = (349.2, 440.0)
# (duration in s, sound on)
PATTERN = [(0.17, True), (0.09, False), (0.50, True), (0.15, False)]


def horn(t, dur):
    attack, release = 0.025, 0.06
    env = min(1.0, t / attack, max(0.0, (dur - t) / release))
    vib = 1 + 0.004 * math.sin(2 * math.pi * 5.5 * t)
    s = 0.0
    for f in TONES:
        for n in range(1, 9):  # harmonics for a brass timbre
            s += math.sin(2 * math.pi * f * n * vib * t) / n ** 1.1
    return env * s


def main():
    samples = []
    for dur, on in PATTERN:
        for i in range(int(dur * RATE)):
            samples.append(horn(i / RATE, dur) if on else 0.0)
    peak = max(abs(x) for x in samples) or 1.0
    gain = 0.7 * 32767 / peak
    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    with wave.open(OUT, "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(RATE)
        w.writeframes(b"".join(struct.pack("<h", int(x * gain)) for x in samples))
    print(f"Written: {OUT} ({len(samples) / RATE:.2f} s)")


if __name__ == "__main__":
    main()
