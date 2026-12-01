#!/usr/bin/env python3
"""Build Media/GuidingWindWisp.tga (512x512 RGBA, 2x2 grid of 256x256 tiles) for Irrwischzug:

  (0, 0) Living Wisp Core: incandescent pearl heart, organic 3-fold spirit-flame petals,
         delicate 6-ray starlight glint and smooth Gaussian aura.
  (1, 0) Runic Spirit Halo: thin calligraphic astral ring with waxing-crescent taper,
         fine inner filament and 8 luminous rune-nodes around the rim.
  (0, 1) Aerodynamic Comet-Spark: hot pinpoint head (+x) with silky feathered tail (-x),
         oriented along +x so SetRotation(atan2(dy, dx)) tracks flow tangent directly.
  (1, 1) Volumetric Air-Bloom: soft luminous mist puff for awakening and horizon beacon.

Pure Python standard library (zero external dependencies). Uncompressed 32-bit BGRA TGA
with top-left origin, matching the other Guiding Wind textures.
"""
from math import atan2, cos, exp, hypot, pi, sin
from pathlib import Path
from struct import pack

TILE = 256
SIZE = TILE * 2
TARGET = Path(__file__).resolve().parents[1] / "Media" / "GuidingWindWisp.tga"


def clamp(v, lo=0.0, hi=1.0):
    return lo if v < lo else (hi if v > hi else v)


def smoothstep(edge0, edge1, x):
    t = clamp((x - edge0) / (edge1 - edge0))
    return t * t * (3.0 - 2.0 * t)


def tile_wisp_core(nx, ny):
    """(0,0) Living Azerothian Wisp orb: hot pearl core + organic flame petals + star glint."""
    r = hypot(nx, ny)
    if r >= 0.96:
        return 0.0, 0.0, 0.0, 0.0
    ang = atan2(ny, nx)

    # Edge envelope guarantees exact zero alpha before tile boundary (no bilinear bleed).
    edge = 1.0 - smoothstep(0.72, 0.96, r)

    # Incandescent pinpoint heart + warm inner orb.
    core = exp(-r * r * 36.0)
    inner = exp(-r * r * 9.5)

    # Organic 3-fold swirling spirit-flame petals around the core.
    swirl = ang + r * 3.4
    petals = 0.5 + 0.5 * cos(3.0 * swirl)
    petals2 = 0.5 + 0.5 * cos(5.0 * (ang - r * 2.1) + 0.9)
    flame = exp(-((r - 0.16) / 0.24) ** 2) * (0.38 * (petals ** 1.8) + 0.22 * (petals2 ** 2.2))

    # Delicate 6-ray starlight diffraction cross.
    rays = (abs(cos(3.0 * ang)) ** 18.0) * exp(-r * 3.8) * 0.55

    # Soft outer atmospheric aura.
    aura = exp(-r * r * 3.4) * 0.42

    lum = clamp(core * 1.15 + inner * 0.72 + flame + rays + aura) * edge
    # Whiter at the incandescent center, slightly cooler-neutral in the halo for vertex tinting.
    white_mix = clamp(core * 0.95 + inner * 0.35)
    c = 0.86 + 0.14 * white_mix
    a = clamp((core * 1.0 + inner * 0.80 + flame * 0.78 + rays * 0.65 + aura * 0.62) * edge)
    return clamp(c * (0.94 + 0.06 * lum)), clamp(c * (0.97 + 0.03 * lum)), clamp(c), a


def tile_spirit_halo(nx, ny):
    """(1,0) Calligraphic runic spirit ring with 8 luminous rim nodes and inner filament."""
    r = hypot(nx, ny)
    if r >= 0.96 or r <= 0.12:
        return 0.0, 0.0, 0.0, 0.0
    ang = atan2(ny, nx)
    edge = 1.0 - smoothstep(0.84, 0.96, r)

    # Primary outer calligraphic ring at r = 0.68 with gentle waxing-crescent taper.
    taper = 0.58 + 0.42 * cos(ang - 0.6)
    ring_w = 0.018 + 0.024 * taper
    d_outer = abs(r - 0.68)
    outer_core = exp(-((d_outer / ring_w) ** 2)) * (0.68 + 0.32 * taper)
    outer_glow = exp(-((d_outer / (ring_w * 3.4)) ** 2)) * 0.34

    # Secondary delicate inner crescent filament at r = 0.50 (phase-shifted opposite).
    taper2 = 0.50 + 0.50 * cos(ang + 2.4)
    d_inner = abs(r - 0.50)
    inner_ring = exp(-((d_inner / 0.015) ** 2)) * 0.46 * (taper2 ** 1.3)
    inner_glow = exp(-((d_inner / 0.055) ** 2)) * 0.16 * taper2

    # 8 luminous rune-beads / star-nodes nestled on the outer ring (4 major + 4 minor).
    nodes = 0.0
    for k in range(8):
        a_k = k * (pi / 4.0)
        cx, cy = 0.68 * cos(a_k), 0.68 * sin(a_k)
        dn = hypot(nx - cx, ny - cy)
        major = (k % 2 == 0)
        rad = 0.044 if major else 0.028
        strength = 0.92 if major else 0.52
        nodes += exp(-((dn / rad) ** 2)) * strength

    # Subtle radial filigree ticks on the 4 cardinal points.
    cardinal = (abs(cos(2.0 * ang)) ** 32.0) * exp(-((r - 0.68) / 0.11) ** 2) * 0.42

    intensity = clamp(outer_core + outer_glow + inner_ring + inner_glow + nodes + cardinal) * edge
    return 1.0, 1.0, 1.0, intensity


def tile_comet_spark(nx, ny):
    """(0,1) Aerodynamic stardust comet-spark oriented toward +x (head at +0.52, tail to -0.88)."""
    if abs(nx) >= 0.95 or abs(ny) >= 0.95:
        return 0.0, 0.0, 0.0, 0.0

    # Hot pinpoint head near (+0.48, 0).
    dh = hypot((nx - 0.48) * 1.15, ny * 1.65)
    head = exp(-dh * dh * 24.0)
    head_halo = exp(-dh * dh * 5.2) * 0.48

    # Feathered silky comet tail streaming toward -x.
    tail = 0.0
    if nx < 0.52:
        # u = 0 at head (+0.52), u = 1 at tail tip (-0.88).
        u = clamp((0.52 - nx) / 1.40)
        width = 0.055 + 0.13 * (1.0 - u) * (u ** 0.45)
        cross = exp(-((ny / width) ** 2))
        along = ((1.0 - u) ** 1.55) * smoothstep(0.0, 0.08, u)
        # Fine bright spine inside the tail.
        spine = exp(-((ny / (width * 0.36)) ** 2)) * ((1.0 - u) ** 1.25) * 0.65
        tail = (cross * 0.55 + spine) * along

    edge_x = 1.0 - smoothstep(0.82, 0.95, abs(nx))
    edge_y = 1.0 - smoothstep(0.70, 0.95, abs(ny))
    alpha = clamp((head + head_halo + tail) * edge_x * edge_y)
    return 1.0, 1.0, 1.0, alpha


def tile_air_bloom(nx, ny):
    """(1,1) Soft volumetric spirit-mist bloom for awakening aura & distant horizon beacon."""
    r = hypot(nx, ny)
    if r >= 0.96:
        return 0.0, 0.0, 0.0, 0.0
    ang = atan2(ny, nx)
    edge = 1.0 - smoothstep(0.68, 0.96, r)

    soft = exp(-r * r * 3.8) * 0.72
    center = exp(-r * r * 14.0) * 0.55
    # Subtle 4-fold organic cloudiness so it feels airy rather than geometric.
    mist = 0.88 + 0.12 * cos(4.0 * ang + r * 2.2)
    alpha = clamp((soft + center) * mist * edge)
    return 1.0, 1.0, 1.0, alpha


def main():
    buf = bytearray(SIZE * SIZE * 4)
    tiles = (
        (0, 0, tile_wisp_core),
        (1, 0, tile_spirit_halo),
        (0, 1, tile_comet_spark),
        (1, 1, tile_air_bloom),
    )
    inv_half = 2.0 / (TILE - 1)

    for tx, ty, fn in tiles:
        ox = tx * TILE
        oy = ty * TILE
        for py in range(TILE):
            ny = 1.0 - py * inv_half  # +1 top, -1 bottom
            row_offset = ((oy + py) * SIZE + ox) * 4
            for px in range(TILE):
                nx = px * inv_half - 1.0  # -1 left, +1 right
                r, g, b, a = fn(nx, ny)
                idx = row_offset + px * 4
                buf[idx] = int(b * 255.0 + 0.5)
                buf[idx + 1] = int(g * 255.0 + 0.5)
                buf[idx + 2] = int(r * 255.0 + 0.5)
                buf[idx + 3] = int(a * 255.0 + 0.5)

    # Uncompressed 32-bit BGRA TGA, top-left origin (descriptor 0x28).
    header = pack("<BBBHHBHHHHBB", 0, 0, 2, 0, 0, 0, 0, 0, SIZE, SIZE, 32, 0x28)
    TARGET.write_bytes(header + bytes(buf))
    print(f"Wrote {TARGET} ({len(buf) + len(header)} bytes)")


if __name__ == "__main__":
    main()
