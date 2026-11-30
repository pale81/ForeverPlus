#!/usr/bin/env python3
"""Build the textures of the Guiding Wind style "Seidensturm" (Modules/GuidingWindSilk.lua):

1. Media/GuidingWindSilkSheen.tga (128x64): broad, fibrous sheen band for SimpleLine segments.
   u runs along the line with the same end feathering as GuidingWindRibbon (18 % overlap per side),
   v runs across the band: soft body with fine grass-like streaks.
2. Media/GuidingWindSilkVignette.tga (128x128): black, transparent centre, soft dark edges.
3. Media/GuidingWindSilkGlow.tga (64x64): soft round glow with a small bright core.
"""
from math import exp, hypot, sin
from pathlib import Path
from struct import pack

MEDIA_DIR = Path(__file__).resolve().parent.parent / "Media"


def clamp(v, lo=0.0, hi=1.0):
    return lo if v < lo else (hi if v > hi else v)


def smoothstep(edge0, edge1, x):
    t = clamp((x - edge0) / (edge1 - edge0))
    return t * t * (3.0 - 2.0 * t)


def sheen(u, v):
    if v <= 0.02 or v >= 0.98 or u <= 0.005 or u >= 0.995:
        return 1.0, 0.0
    ramp = 0.265
    end_fade = min(clamp(u / ramp), clamp((1.0 - u) / ramp)) ** 0.85
    dv = v - 0.5
    body = exp(-((dv / 0.26) ** 2))
    # Fine streaks across the band, like grass blades turning their pale side to the wind.
    streaks = 0.62 + 0.38 * (0.5 + 0.5 * sin(v * 61.0 + 1.7 * sin(v * 13.0)))
    core = exp(-((dv / 0.09) ** 2)) * 0.35
    edge = smoothstep(0.02, 0.18, v) * smoothstep(0.98, 0.82, v)
    return 1.0, clamp((body * streaks + core) * edge * end_fade * 0.9)


def vignette(u, v):
    r = hypot((u - 0.5) / 0.5, (v - 0.5) / 0.5)
    return 0.0, smoothstep(0.55, 1.35, r) ** 1.4


def glow(u, v):
    r = hypot(u - 0.5, v - 0.5) / 0.5
    if r >= 1.0:
        return 1.0, 0.0
    halo = exp(-((r / 0.45) ** 2)) * 0.75
    core = exp(-((r / 0.12) ** 2))
    return 1.0, clamp((halo + core) * smoothstep(1.0, 0.8, r))


def write_tga(name, width, height, sampler):
    pixels = bytearray()
    for py in range(height):
        for px in range(width):
            bright, alpha = sampler((px + 0.5) / width, (py + 0.5) / height)
            c = round(clamp(bright) * 255)
            # BGRA, top-left origin (descriptor 0x28)
            pixels.extend((c, c, c, round(clamp(alpha) * 255)))
    header = pack("<BBBHHBHHHHBB", 0, 0, 2, 0, 0, 0, 0, 0, width, height, 32, 0x28)
    path = MEDIA_DIR / name
    path.write_bytes(header + pixels)
    print(f"written {len(header) + len(pixels)} bytes to {path} ({width}x{height})")


def main():
    write_tga("GuidingWindSilkSheen.tga", 128, 64, sheen)
    write_tga("GuidingWindSilkVignette.tga", 128, 128, vignette)
    write_tga("GuidingWindSilkGlow.tga", 64, 64, glow)


if __name__ == "__main__":
    main()
