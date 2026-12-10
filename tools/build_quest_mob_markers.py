#!/usr/bin/env python3
"""Build Media/QuestMobMarkers.tga: quest enemy marker styles (512x256 RGBA).

Layout (4x2 tiles of 128x128, UV origin top-left, markers point down at the unit):
  Tile (0, 0): arrow       - Bold gold down arrow, dark outline, soft glow.
  Tile (1, 0): pin         - Dark map pin with gold rim and gold "!".
  Tile (2, 0): chevron     - Double chevron, upper one fainter (bobbed in game).
  Tile (3, 0): diamond     - Gold waypoint diamond with bright core, soft glow.
  Tile (0, 1): exclamation - Gold "!" with dark outline.
  Tile (1, 1): halo        - Soft yellow halo behind the "!" (pulsed in game).
  Tile (2, 1): sword       - Pale gold diamond with a dark sword and downward tip.
  Tile (3, 1) stays empty.

Gold with a dark outline and drop shadow keeps the markers legible on snow,
sand, grass and dark ground alike.
"""
from math import hypot
from pathlib import Path
from struct import pack

WIDTH, HEIGHT = 512, 256
TILE = 128
TARGET = Path(__file__).resolve().parent.parent / "Media/QuestMobMarkers.tga"

OUTLINE = (0.17, 0.09, 0.0)
GLOW = (1.0, 0.81, 0.25)
CORE = (1.0, 0.965, 0.78)
PIN_BG = (0.11, 0.07, 0.03)


def clamp(v, lo=0.0, hi=1.0):
    return lo if v < lo else (hi if v > hi else v)


def smoothstep(edge0, edge1, x):
    t = clamp((x - edge0) / (edge1 - edge0))
    return t * t * (3.0 - 2.0 * t)


def sd_segment(px, py, ax, ay, bx, by):
    vx, vy = bx - ax, by - ay
    wx, wy = px - ax, py - ay
    denom = vx * vx + vy * vy
    h = clamp((wx * vx + wy * vy) / denom) if denom > 1e-9 else 0.0
    return hypot(wx - vx * h, wy - vy * h)


def sd_polygon(px, py, pts):
    """Signed distance to a simple closed polygon (negative inside)."""
    n = len(pts)
    min_d = 1e9
    inside = False
    j = n - 1
    for i in range(n):
        xi, yi = pts[i]
        xj, yj = pts[j]
        min_d = min(min_d, sd_segment(px, py, xj, yj, xi, yi))
        if ((yi > py) != (yj > py)) and (px < (xj - xi) * (py - yi) / (yj - yi) + xi):
            inside = not inside
        j = i
    return -min_d if inside else min_d


def sd_polyline(px, py, pts, half_width):
    return min(sd_segment(px, py, *pts[i], *pts[i + 1]) for i in range(len(pts) - 1)) - half_width


def gold(y):
    """Vertical gold gradient: pale at the top, deep amber at the bottom."""
    t = clamp((0.85 - y) / 1.7)
    if t < 0.45:
        k = t / 0.45
        return (1.0, 0.945 + (0.824 - 0.945) * k, 0.627 + (0.227 - 0.627) * k)
    k = (t - 0.45) / 0.55
    return (1.0 + (0.878 - 1.0) * k, 0.824 + (0.541 - 0.824) * k, 0.227 * (1.0 - k))


class Pixel:
    def __init__(self):
        self.r = self.g = self.b = self.a = 0.0

    def over(self, rgb, alpha):
        if alpha <= 0.0:
            return
        out = alpha + self.a * (1.0 - alpha)
        self.r = (rgb[0] * alpha + self.r * self.a * (1.0 - alpha)) / out
        self.g = (rgb[1] * alpha + self.g * self.a * (1.0 - alpha)) / out
        self.b = (rgb[2] * alpha + self.b * self.a * (1.0 - alpha)) / out
        self.a = out

    def rgba(self):
        return self.r, self.g, self.b, self.a


AA = 0.02


def cover(d, edge=0.0):
    return 1.0 - smoothstep(edge - AA, edge + AA, d)


def outlined(px, d, d_shadow, fill_rgb, outline=0.075, glow=0.0):
    """Glow, drop shadow, dark outline and fill, back to front."""
    if glow > 0.0:
        px.over(GLOW, (1.0 - smoothstep(outline, outline + 0.26, d)) * glow)
    px.over((0.0, 0.0, 0.0), (1.0 - smoothstep(outline - 0.01, outline + 0.08, d_shadow)) * 0.5)
    px.over(OUTLINE, cover(d, outline) * 0.96)
    px.over(fill_rgb, cover(d))


def shadow(fn, x, y):
    return fn(x + 0.02, y + 0.06)


ARROW = ((-0.26, 0.74), (0.26, 0.74), (0.26, 0.08), (0.58, 0.08), (0.0, -0.70), (-0.58, 0.08), (-0.26, 0.08))


def tile_arrow(x, y):
    px = Pixel()
    d = sd_polygon(x, y, ARROW)
    outlined(px, d, shadow(lambda a, b: sd_polygon(a, b, ARROW), x, y), gold(y), glow=0.55)
    # Light edge on the upper left of the shaft
    px.over(CORE, cover(sd_segment(x, y, -0.16, 0.64, -0.16, 0.16) - 0.035) * cover(d) * 0.55)
    return px.rgba()


PIN_CENTER, PIN_R = (0.0, 0.20), 0.58


def sd_pin(x, y):
    circle = hypot(x - PIN_CENTER[0], y - PIN_CENTER[1]) - PIN_R
    tip = sd_polygon(x, y, ((-0.36, -0.22), (0.36, -0.22), (0.0, -0.82)))
    return min(circle, tip)


def sd_bang(x, y, top, bottom, top_w, bottom_w, dot_y, dot_r):
    bar = sd_polygon(x, y, ((-top_w, top), (top_w, top), (bottom_w, bottom), (-bottom_w, bottom)))
    # Rounded ends on the bar
    bar = min(bar, hypot(x, y - top) - top_w, hypot(x, y - bottom) - bottom_w)
    return min(bar, hypot(x, y - dot_y) - dot_r)


def tile_pin(x, y):
    px = Pixel()
    d = sd_pin(x, y)
    px.over((0.0, 0.0, 0.0), (1.0 - smoothstep(0.06, 0.16, sd_pin(x + 0.02, y + 0.06))) * 0.55)
    px.over(OUTLINE, cover(d, 0.06))
    px.over(gold(y), cover(d))
    px.over(PIN_BG, cover(hypot(x - PIN_CENTER[0], y - PIN_CENTER[1]) - PIN_R, -0.11))
    px.over(gold(y), cover(sd_bang(x, y, 0.56, 0.16, 0.095, 0.06, -0.02, 0.085)))
    return px.rgba()


CHEVRON_LOW = ((-0.62, 0.06), (0.0, -0.56), (0.62, 0.06))
CHEVRON_HIGH = ((-0.54, 0.70), (0.0, 0.18), (0.54, 0.70))


def tile_chevron(x, y):
    px = Pixel()
    d_high = sd_polyline(x, y, CHEVRON_HIGH, 0.09)
    d_low = sd_polyline(x, y, CHEVRON_LOW, 0.12)
    high = Pixel()
    outlined(high, d_high, sd_polyline(x + 0.02, y + 0.06, CHEVRON_HIGH, 0.09), gold(y), outline=0.065, glow=0.4)
    px.over((high.r, high.g, high.b), high.a * 0.75)
    outlined(px, d_low, sd_polyline(x + 0.02, y + 0.06, CHEVRON_LOW, 0.12), gold(y), glow=0.55)
    return px.rgba()


DIAMOND = ((0.0, 0.74), (0.50, 0.0), (0.0, -0.74), (-0.50, 0.0))
DIAMOND_CORE = ((0.0, 0.30), (0.20, 0.0), (0.0, -0.30), (-0.20, 0.0))


def tile_diamond(x, y):
    px = Pixel()
    d = sd_polygon(x, y, DIAMOND)
    outlined(px, d, shadow(lambda a, b: sd_polygon(a, b, DIAMOND), x, y), gold(y), glow=0.55)
    px.over(CORE, cover(sd_polygon(x, y, DIAMOND_CORE)))
    return px.rgba()


def bang(x, y):
    return sd_bang(x, y, 0.70, -0.18, 0.20, 0.11, -0.56, 0.17)


def tile_exclamation(x, y):
    px = Pixel()
    outlined(px, bang(x, y), shadow(bang, x, y), gold(y), outline=0.09)
    return px.rgba()


def tile_halo(x, y):
    r = hypot(x / 0.85, y / 0.95)
    a = clamp(1.0 - r) ** 1.2
    return GLOW[0], GLOW[1], GLOW[2], a


SWORD_BADGE = ((0.0, 0.86), (0.67, 0.05), (0.29, -0.43), (0.0, -0.94), (-0.29, -0.43), (-0.67, 0.05))
SWORD_BADGE_FACE = ((0.0, 0.73), (0.55, 0.05), (0.0, -0.66), (-0.55, 0.05))
SWORD = (
    (0.0, 0.52), (0.09, 0.36), (0.09, -0.08), (0.24, -0.08), (0.28, -0.14),
    (0.24, -0.20), (0.06, -0.20), (0.06, -0.34), (0.0, -0.42), (-0.06, -0.34),
    (-0.06, -0.20), (-0.24, -0.20), (-0.28, -0.14), (-0.24, -0.08), (-0.09, -0.08), (-0.09, 0.36),
)


def tile_sword(x, y):
    px = Pixel()
    px.over((0.27, 0.16, 0.07), cover(sd_polygon(x, y, SWORD_BADGE)))
    light = clamp((y + 0.66) / 1.39)
    face = (0.89 + 0.11 * light, 0.71 + 0.19 * light, 0.40 + 0.27 * light)
    px.over(face, cover(sd_polygon(x, y, SWORD_BADGE_FACE)))
    px.over((0.19, 0.16, 0.13), cover(sd_polygon(x, y, SWORD)))
    return px.rgba()


def tile_empty(_x, _y):
    return 0.0, 0.0, 0.0, 0.0


TILES = (
    (tile_arrow, tile_pin, tile_chevron, tile_diamond),
    (tile_exclamation, tile_halo, tile_sword, tile_empty),
)


def sample_tile(fn, local_px, local_py):
    """2x2 supersampled pixel evaluation; x, y in [-1, 1] with +y up."""
    acc_r = acc_g = acc_b = acc_a = 0.0
    for oy in (-0.25, 0.25):
        for ox in (-0.25, 0.25):
            x = ((local_px + 0.5 + ox) / TILE - 0.5) * 2.0
            y = (0.5 - (local_py + 0.5 + oy) / TILE) * 2.0
            r, g, b, a = fn(x, y)
            acc_r += r * a
            acc_g += g * a
            acc_b += b * a
            acc_a += a
    if acc_a <= 1e-6:
        return 0, 0, 0, 0
    return (round(clamp(acc_r / acc_a) * 255), round(clamp(acc_g / acc_a) * 255),
            round(clamp(acc_b / acc_a) * 255), round(clamp(acc_a / 4.0) * 255))


def main():
    pixels = bytearray()
    for py in range(HEIGHT):
        row, local_py = divmod(py, TILE)
        for px in range(WIDTH):
            col, local_px = divmod(px, TILE)
            r, g, b, a = sample_tile(TILES[row][col], local_px, local_py)
            pixels.extend((b, g, r, a))  # BGRA, top-left origin (descriptor 0x28)
    header = pack("<BBBHHBHHHHBB", 0, 0, 2, 0, 0, 0, 0, 0, WIDTH, HEIGHT, 32, 0x28)
    TARGET.write_bytes(header + pixels)
    print(f"written {len(header) + len(pixels)} bytes to {TARGET}")


if __name__ == "__main__":
    main()
