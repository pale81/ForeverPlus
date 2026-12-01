#!/usr/bin/env python3
"""Synthesize the short Solo Party skill sounds. Requires FFmpeg with libmp3lame."""

from array import array
from math import exp, pi, sin
from pathlib import Path
from random import Random
import subprocess
import sys


RATE = 44100
DURATION = 0.52
MEDIA = Path(__file__).resolve().parents[1] / 'Media' / 'SoloPartySkills'


class Cue:
    def __init__(self):
        self.samples = [0.0] * round(RATE * DURATION)
        self.random = Random(2972)

    def tone(self, start, length, volume, frequency, end=None, decay=4):
        """An exponentially decaying tone with an optional linear pitch glide."""
        sweep = ((end if end is not None else frequency) - frequency) / (2 * length)
        for i in range(round(RATE * length)):
            t = i / RATE
            envelope = min(1, t / 0.005, (length - t) / 0.018) * exp(-decay * t / length)
            self.samples[round(start * RATE) + i] += volume * envelope * sin(2 * pi * t * (frequency + sweep * t))

    def rustle(self, start, length, volume, low, high, decay=4):
        """A smooth band of filtered noise, shaped like a strike, scrape or breath."""
        upper, lower = 0, 0
        fast, slow = (1 - exp(-2 * pi * hz / RATE) for hz in (high, low))
        for i in range(round(RATE * length)):
            t = i / RATE
            noise = self.random.uniform(-1, 1)
            upper += fast * (noise - upper)
            lower += slow * (upper - lower)
            envelope = min(1, t / 0.008, (length - t) / 0.023) * exp(-decay * t / length)
            self.samples[round(start * RATE) + i] += volume * envelope * (upper - lower)

    def strike(self, start, volume, frequency, bright=1):
        for ratio, amplitude, length in ((1, 1, 0.25), (2.37, 0.48, 0.18), (4.31, 0.29, 0.13)):
            self.tone(start, length, volume * amplitude, frequency * ratio * bright)
        self.rustle(start, 0.07, 0.85 * volume, 700, 7500)

    def bubble(self, start, volume, frequency, end):
        self.tone(start, 0.13, volume, frequency, end, 3)
        self.rustle(start, 0.07, volume * 0.66, 550, 4200)

    def sparkle(self, pitches):
        for index, hz in enumerate(pitches):
            start = 0.02 + 0.074 * index
            self.tone(start, 0.25, 0.40, hz, decay=4.5)
            self.tone(start, 0.18, 0.11, hz * 2.81, decay=6)

    def encode(self, name, gain):
        peak = max(abs(sample) for sample in self.samples)
        # Keep the cues quiet enough to sit underneath the game's combat and dialogue.
        normalized = array('h', (round(32767 * gain * sample / peak) for sample in self.samples))
        if sys.byteorder == 'big':
            normalized.byteswap()
        subprocess.run([
            'ffmpeg', '-hide_banner', '-loglevel', 'error', '-y', '-f', 's16le', '-ar', str(RATE), '-ac', '1',
            '-i', '-', '-c:a', 'libmp3lame', '-b:a', '96k', str(MEDIA / f'{name}.mp3'),
        ], input=normalized.tobytes(), check=True)


def build():
    MEDIA.mkdir(exist_ok=True)
    for name in ('Fishing', 'Smithing', 'Leatherworking', 'Alchemy', 'Herbalism', 'Cooking', 'Mining',
                 'Tailoring', 'Engineering', 'Enchanting', 'FirstAid', 'Skinning', 'Blades', 'Heavy', 'Ranged',
                 'Brawling', 'Defense', 'Crystal', 'Lockpicking', 'Poisons', 'Book', 'Guns', 'Staves', 'Thrown', 'Riding'):
        cue = Cue()
        if name == 'Fishing':
            cue.rustle(0.012, 0.33, 1.35, 180, 4400)
            cue.bubble(0.02, 0.60, 520, 240)
            cue.bubble(0.16, 0.27, 420, 730)
            cue.bubble(0.24, 0.14, 680, 470)
        elif name == 'Smithing':
            cue.strike(0.012, 0.66, 695)
            cue.strike(0.17, 0.37, 846)
        elif name == 'Leatherworking':
            cue.rustle(0.02, 0.15, 1.3, 260, 1900)
            cue.rustle(0.15, 0.14, 0.75, 340, 3300)
            cue.tone(0.17, 0.14, 0.30, 240, 145)
        elif name == 'Alchemy':
            cue.bubble(0.02, 0.65, 285, 390)
            cue.bubble(0.10, 0.44, 410, 535)
            cue.bubble(0.19, 0.38, 520, 725)
            cue.strike(0.25, 0.18, 1430)
        elif name == 'Herbalism':
            cue.rustle(0.02, 0.24, 1.7, 750, 6800, 2.8)
            cue.rustle(0.16, 0.10, 1.5, 2000, 8800)
            cue.tone(0.17, 0.16, 0.10, 1150)
        elif name == 'Cooking':
            cue.rustle(0.05, 0.40, 1.3, 1450, 8300, 2.3)
            cue.strike(0.02, 0.32, 685, 0.73)
            cue.strike(0.12, 0.13, 890)
        elif name == 'Mining':
            cue.strike(0.012, 0.42, 365)
            cue.rustle(0.013, 0.13, 1.6, 360, 6400)
            cue.strike(0.16, 0.30, 587)
            cue.rustle(0.19, 0.16, 0.55, 1100, 8200)
        elif name == 'Tailoring':
            cue.rustle(0.02, 0.14, 1.05, 1100, 3650, 2.8)
            cue.strike(0.08, 0.13, 1160)
            cue.strike(0.185, 0.19, 1320)
        elif name == 'Engineering':
            for i, pitch in enumerate((550, 698, 502, 930)):
                cue.strike(0.018 + 0.070 * i, 0.32 + 0.08 * (i % 2), pitch)
        elif name == 'Enchanting':
            cue.rustle(0.015, 0.28, 0.36, 970, 5100, 2)
            cue.sparkle((523, 659, 988))
        elif name == 'FirstAid':
            cue.rustle(0.02, 0.19, 1.5, 590, 3900, 3)
            cue.tone(0.16, 0.19, 0.22, 784)
            cue.tone(0.24, 0.18, 0.14, 1047)
        elif name == 'Skinning':
            cue.rustle(0.025, 0.19, 1.8, 380, 3900, 2.9)
            cue.rustle(0.13, 0.18, 1.4, 340, 2700)
            cue.tone(0.065, 0.115, 0.11, 620, 400)
        elif name == 'Blades':
            cue.rustle(0.018, 0.21, 1.0, 820, 4600)
            cue.tone(0.027, 0.26, 0.25, 1500, 850)
            cue.tone(0.05, 0.24, 0.16, 2110)
        elif name == 'Heavy':
            cue.rustle(0.030, 0.22, 0.9, 330, 3600)
            cue.tone(0.043, 0.23, 0.58, 155, 96)
            cue.strike(0.055, 0.35, 440)
        elif name == 'Ranged':
            cue.tone(0.025, 0.27, 0.55, 365, 180, 4.3)
            cue.tone(0.025, 0.15, 0.24, 702, 305)
            cue.rustle(0.04, 0.13, 0.62, 920, 3900)
        elif name == 'Brawling':
            cue.tone(0.033, 0.18, 0.55, 132, 65, 4.5)
            cue.rustle(0.014, 0.20, 1.9, 210, 3870)
            cue.rustle(0.10, 0.16, 0.68, 600, 3900)
        elif name == 'Defense':
            cue.tone(0.016, 0.24, 0.36, 176, 130)
            cue.strike(0.015, 0.49, 493)
            cue.strike(0.105, 0.25, 402)
        elif name == 'Crystal':
            cue.sparkle((987, 1319, 1568))
        elif name == 'Lockpicking':
            cue.strike(0.02, 0.30, 1130)
            cue.strike(0.095, 0.23, 1440)
            cue.strike(0.22, 0.45, 820)
            cue.tone(0.23, 0.19, 0.28, 272, 162)
        elif name == 'Poisons':
            cue.bubble(0.029, 0.61, 370, 180)
            cue.bubble(0.145, 0.32, 210, 435)
            cue.rustle(0.12, 0.33, 0.8, 1100, 4200, 2.4)
        elif name == 'Book':
            cue.rustle(0.021, 0.20, 1.5, 670, 3900, 3.2)
            cue.rustle(0.125, 0.15, 0.90, 340, 4900)
            cue.tone(0.17, 0.17, 0.20, 294, 200)
        elif name == 'Guns':
            cue.strike(0.02, 0.26, 1140)
            cue.rustle(0.11, 0.22, 1.9, 100, 4800, 4.8)
            cue.tone(0.11, 0.19, 0.34, 125, 78)
        elif name == 'Staves':
            cue.strike(0.024, 0.46, 384)
            cue.strike(0.158, 0.28, 484)
            cue.rustle(0.025, 0.16, 0.88, 310, 2100)
        elif name == 'Thrown':
            cue.rustle(0.014, 0.185, 1.25, 550, 5900, 2.5)
            cue.tone(0.027, 0.22, 0.25, 1100, 430)
            cue.strike(0.175, 0.24, 760)
        elif name == 'Riding':
            for i, pitch in enumerate((278, 215, 310, 247)):
                start = 0.020 + i * 0.075
                cue.tone(start, 0.12, 0.43, pitch, pitch * 0.66)
                cue.rustle(start, 0.09, 0.75, 196, 2400)
        cue.encode(name, 0.25 if name in ('Blades', 'Smithing', 'Engineering', 'Crystal', 'Enchanting') else 0.30)


if __name__ == '__main__':
    build()
