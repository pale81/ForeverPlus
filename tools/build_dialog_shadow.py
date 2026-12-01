#!/usr/bin/env python3
"""Build the soft shadow behind the words of a talk shown as a film: black, dense in the middle, fading out
smoothly towards an ellipse at the edges (no hard box behind the text)."""
from math import hypot
from pathlib import Path
from struct import pack

WIDTH, HEIGHT = 256, 128
INNER = 0.35  # up to this share of the radius the shadow is full
TARGET = Path(__file__).resolve().parent.parent / "Media/Bubble/soft-shadow.tga"


def smoothstep(edge0, edge1, value):
    t = max(0.0, min(1.0, (value - edge0) / (edge1 - edge0)))
    return t * t * (3 - 2 * t)


def main():
    pixels = bytearray()
    for y in range(HEIGHT):
        for x in range(WIDTH):
            r = hypot((x + 0.5 - WIDTH / 2) / (WIDTH / 2), (y + 0.5 - HEIGHT / 2) / (HEIGHT / 2))
            alpha = 1 - smoothstep(INNER, 1.0, r)
            pixels.extend((0, 0, 0, round(255 * alpha)))
    header = pack("<BBBHHBHHHHBB", 0, 0, 2, 0, 0, 0, 0, 0, WIDTH, HEIGHT, 32, 0x28)
    TARGET.write_bytes(header + pixels)
    print("written to", TARGET)


if __name__ == "__main__":
    main()
