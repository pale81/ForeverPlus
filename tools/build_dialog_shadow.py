#!/usr/bin/env python3
"""Build the textures of a talk shown as a film: the soft shadow behind its words (black, dense in the middle,
fading out smoothly towards an ellipse at the edges, no hard box behind the text) and the vignette over the
screen (clear in the middle, darker towards the edges and corners)."""
from math import hypot
from pathlib import Path
from struct import pack

WIDTH, HEIGHT = 256, 128
INNER = 0.35  # up to this share of the radius the shadow is full
MEDIA = Path(__file__).resolve().parent.parent / "Media/Bubble"
VIGNETTE_SIZE = 256
VIGNETTE_CLEAR, VIGNETTE_DARK = 0.45, 0.75  # clear up to this share of the radius; alpha at the corners


def smoothstep(edge0, edge1, value):
    t = max(0.0, min(1.0, (value - edge0) / (edge1 - edge0)))
    return t * t * (3 - 2 * t)


def write(name, width, height, alpha_at):
    pixels = bytearray()
    for y in range(height):
        for x in range(width):
            alpha = alpha_at((x + 0.5 - width / 2) / (width / 2), (y + 0.5 - height / 2) / (height / 2))
            pixels.extend((0, 0, 0, round(255 * alpha)))
    header = pack("<BBBHHBHHHHBB", 0, 0, 2, 0, 0, 0, 0, 0, width, height, 32, 0x28)
    target = MEDIA / name
    target.write_bytes(header + pixels)
    print("written to", target)


def main():
    write("soft-shadow.tga", WIDTH, HEIGHT, lambda u, v: 1 - smoothstep(INNER, 1.0, hypot(u, v)))
    # Radius 1 at the middle of each edge, about 1.41 in the corners: the corners darkest.
    write("vignette.tga", VIGNETTE_SIZE, VIGNETTE_SIZE,
          lambda u, v: VIGNETTE_DARK * smoothstep(VIGNETTE_CLEAR, 1.41, hypot(u, v)))


if __name__ == "__main__":
    main()
