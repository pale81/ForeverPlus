#!/usr/bin/env python3
"""Build Media/WorldReactionsFrost.tga: frosted screen-edge rime & Eisblumen (512x512 RGBA, BLEND).

Designed to remain clearly visible on BOTH bright white snow and dark night backgrounds by
pairing a cool glacial slate-blue frosted-glass shadow/rime base with crisp icy-white
crystalline frost-fern (Eisblumen) fronds.

Layout (top-to-bottom in UV space, v = 0 at top, v = 1 at bottom):
  Quadrant (0, 0) px=  0..255, py=  0..255 (u=0.0..0.5, v=0.0..0.5):
    Primary corner frost rime + sweeping Eisblumen ferns anchored at top-left (0, 0).
  Quadrant (1, 0) px=256..511, py=  0..255 (u=0.5..1.0, v=0.0..0.5):
    Second distinct corner Eisblumen variant anchored at top-left (0, 0) for non-repetitive corners.
  Quadrant (0, 1) px=  0..255, py=256..511 (u=0.0..0.5, v=0.5..1.0):
    Horizontal screen-edge frosted glass rim + feathery ice-fern sprigs growing inward from v = 0.
  Quadrant (1, 1) px=256..511, py=256..511 (u=0.5..1.0, v=0.5..1.0):
    Delicate late-stage Eisblumen tendril spray growing inward from the edge (v = 0).
"""
from math import atan2, cos, exp, floor, hypot, pi, sin, sqrt
from pathlib import Path
from struct import pack

SIZE = 512
TILE = 256
TARGET = Path(__file__).resolve().parent.parent / "Media/WorldReactionsFrost.tga"


def clamp(v, lo=0.0, hi=1.0):
    return lo if v < lo else (hi if v > hi else v)


def smoothstep(edge0, edge1, x):
    if edge0 == edge1:
        return 0.0 if x < edge0 else 1.0
    t = clamp((x - edge0) / (edge1 - edge0))
    return t * t * (3.0 - 2.0 * t)


def hash2(ix, iy, seed=0):
    n = (ix * 374761393 + iy * 668265263 + seed * 1442695041) & 0xFFFFFFFF
    n = ((n ^ (n >> 13)) * 1274126177) & 0xFFFFFFFF
    n = n ^ (n >> 16)
    return (n & 0xFFFFFF) / 16777216.0


def value_noise(x, y, seed=0):
    ix = floor(x)
    iy = floor(y)
    fx = x - ix
    fy = y - iy
    ux = fx * fx * (3.0 - 2.0 * fx)
    uy = fy * fy * (3.0 - 2.0 * fy)
    a = hash2(ix, iy, seed)
    b = hash2(ix + 1, iy, seed)
    c = hash2(ix, iy + 1, seed)
    d = hash2(ix + 1, iy + 1, seed)
    return (a + (b - a) * ux) + ((c + (d - c) * ux) - (a + (b - a) * ux)) * uy


def fbm(x, y, octaves=4, seed=0):
    total = 0.0
    amp = 0.5
    freq = 1.0
    norm = 0.0
    for i in range(octaves):
        total += amp * value_noise(x * freq, y * freq, seed + i * 31)
        norm += amp
        freq *= 2.07
        amp *= 0.5
    return total / norm


def new_canvas():
    # Two-channel frost buffer per tile:
    #   rime[i]: frosted-glass / cool ice-shadow base (0..1)
    #   crystal[i]: crisp bright crystalline ridge / needle highlight (0..1)
    n = TILE * TILE
    return [0.0] * n, [0.0] * n


def stamp_needle(rime, crystal, x0, y0, x1, y1, r_base, r_tip, strength, shadow_pad=2.2):
    """Draw a tapered crystalline frost needle with a soft cool-blue rime halo underneath."""
    dx = x1 - x0
    dy = y1 - y0
    seg_len = hypot(dx, dy)
    if seg_len < 1e-4:
        return
    inv_len2 = 1.0 / (seg_len * seg_len)
    pad = max(r_base, r_tip) * shadow_pad + 3.0
    min_x = max(0, int(floor(min(x0, x1) - pad)))
    max_x = min(TILE - 1, int(floor(max(x0, x1) + pad)) + 1)
    min_y = max(0, int(floor(min(y0, y1) - pad)))
    max_y = min(TILE - 1, int(floor(max(y0, y1) + pad)) + 1)

    for py in range(min_y, max_y + 1):
        py_c = py + 0.5
        row = py * TILE
        vy = py_c - y0
        for px in range(min_x, max_x + 1):
            px_c = px + 0.5
            vx = px_c - x0
            t = clamp((vx * dx + vy * dy) * inv_len2)
            cx = x0 + dx * t
            cy = y0 + dy * t
            dist = hypot(px_c - cx, py_c - cy)

            # Slight taper toward tip + crisp bright core
            rad = r_base + (r_tip - r_base) * t
            core = smoothstep(rad + 1.1, max(0.0, rad * 0.25), dist)
            halo_r = rad * shadow_pad + 1.8
            halo = smoothstep(halo_r, 0.0, dist)

            # Taper intensity gently at the very tip
            tip_env = 1.0 - 0.35 * t * t
            idx = row + px
            c_val = core * strength * tip_env
            r_val = halo * strength * 0.68 * tip_env
            if c_val > crystal[idx]:
                crystal[idx] = c_val
            if r_val > rime[idx]:
                rime[idx] = r_val


def draw_fern_frond(rime, crystal, x0, y0, angle, length, curve, width, depth, strength, seed):
    """Draw a curved Eisblumen frost-fern frond with feathery crystalline side-branches."""
    steps = max(8, int(length / 4.5))
    px, py = x0, y0
    ang = angle
    step_len = length / steps
    for s in range(steps):
        t = s / float(steps)
        t_next = (s + 1) / float(steps)
        # Organic gentle curvature along the frond
        wobble = (hash2(s, depth, seed) - 0.5) * 0.07
        ang = angle + curve * (t * t) + wobble
        nx = px + cos(ang) * step_len
        ny = py + sin(ang) * step_len

        w0 = width * (1.0 - 0.68 * t)
        w1 = width * (1.0 - 0.68 * t_next)
        stamp_needle(rime, crystal, px, py, nx, ny, w0, w1, strength * (1.0 - 0.22 * t))

        # Feathery side-needles (classic ~48-62 deg ice crystal branching)
        if depth > 0 and s >= 1 and s < steps - 1:
            envelope = sin(clamp((t - 0.04) / 0.92) * pi)
            if envelope > 0.12:
                for side in (-1.0, 1.0):
                    h = hash2(s * 7 + (1 if side > 0 else 2), depth * 13, seed)
                    if h < 0.16:
                        continue
                    branch_ang = ang + side * (0.78 + 0.24 * h)
                    branch_len = length * (0.16 + 0.18 * envelope) * (0.78 + 0.42 * h)
                    if depth >= 2 and branch_len > 14.0 and (s % 2 == 0):
                        draw_fern_frond(
                            rime, crystal, nx, ny,
                            branch_ang, branch_len,
                            curve * 0.35 * side,
                            max(0.75, w0 * 0.72),
                            depth - 1,
                            strength * (0.76 + 0.14 * envelope),
                            seed + s * 17 + (3 if side > 0 else 9),
                        )
                    else:
                        bx = nx + cos(branch_ang) * branch_len
                        by = ny + sin(branch_ang) * branch_len
                        stamp_needle(
                            rime, crystal, nx, ny, bx, by,
                            max(0.65, w0 * 0.65), 0.35,
                            strength * (0.68 + 0.18 * envelope),
                            shadow_pad=2.0,
                        )
                        # Tiny crystalline sub-barbs near the midpoint of longer needles
                        if branch_len > 9.0:
                            mx = nx + (bx - nx) * 0.52
                            my = ny + (by - ny) * 0.52
                            for sub_side in (-1.0, 1.0):
                                sub_ang = branch_ang + sub_side * 0.88
                                sub_len = branch_len * 0.42
                                stamp_needle(
                                    rime, crystal, mx, my,
                                    mx + cos(sub_ang) * sub_len,
                                    my + sin(sub_ang) * sub_len,
                                    0.55, 0.25,
                                    strength * 0.52,
                                    shadow_pad=1.8,
                                )
        px, py = nx, ny


def draw_rosette(rime, crystal, cx, cy, radius, arms, strength, seed):
    """Draw a delicate 6-fold star-like frost rosette nestled in the rime."""
    base_rot = hash2(int(cx), int(cy), seed) * pi
    for i in range(arms):
        ang = base_rot + (2.0 * pi * i) / arms
        len_i = radius * (0.82 + 0.28 * hash2(i, arms, seed))
        ex = cx + cos(ang) * len_i
        ey = cy + sin(ang) * len_i
        stamp_needle(rime, crystal, cx, cy, ex, ey, 1.05, 0.35, strength, shadow_pad=2.1)
        for frac in (0.42, 0.70):
            mx = cx + cos(ang) * len_i * frac
            my = cy + sin(ang) * len_i * frac
            b_len = len_i * (0.36 if frac < 0.5 else 0.24)
            for side in (-1.0, 1.0):
                bang = ang + side * 0.92
                stamp_needle(
                    rime, crystal, mx, my,
                    mx + cos(bang) * b_len,
                    my + sin(bang) * b_len,
                    0.70, 0.25, strength * 0.72, shadow_pad=1.8,
                )


def add_corner_rime_base(rime, crystal, seed, spread=0.72):
    """Add soft frosted-glass rime haze concentrated in the top-left corner (0, 0)."""
    for py in range(TILE):
        v = (py + 0.5) / TILE
        row = py * TILE
        for px in range(TILE):
            u = (px + 0.5) / TILE
            # Distance from top-left corner, weighted slightly along both screen edges
            d_corner = hypot(u, v)
            d_edge = min(u, v)
            n1 = fbm(u * 6.5, v * 6.5, octaves=4, seed=seed)
            n2 = fbm(u * 16.0 + 3.1, v * 16.0 + 1.7, octaves=3, seed=seed + 77)

            # Soft frosted glass veil in corner + tapering rim along top/left edges
            corner_veil = smoothstep(spread, 0.04, d_corner + (n1 - 0.5) * 0.26)
            edge_veil = smoothstep(0.30, 0.0, d_edge + (n1 - 0.5) * 0.14) * smoothstep(0.95, 0.12, max(u, v))
            veil = clamp(max(corner_veil * 0.74, edge_veil * 0.44))

            # Clean fade to 0 before hitting the inner tile borders (u=1 or v=1) so no hard seam
            border_fade = smoothstep(0.98, 0.76, u) * smoothstep(0.98, 0.76, v)
            veil *= border_fade

            # Subtle granular frost sparkle inside the veil
            grain = smoothstep(0.54, 0.84, n2) * veil * 0.36
            idx = row + px
            rime[idx] = clamp(max(rime[idx], veil * 0.78))
            crystal[idx] = clamp(max(crystal[idx], grain))


def add_edge_rime_base(rime, crystal, seed, depth_v=0.46):
    """Add soft frosted-glass rime along the top edge (v = 0), fading cleanly at u=0, u=1, v=1."""
    for py in range(TILE):
        v = (py + 0.5) / TILE
        row = py * TILE
        for px in range(TILE):
            u = (px + 0.5) / TILE
            n1 = fbm(u * 7.0, v * 7.0, octaves=4, seed=seed)
            n2 = fbm(u * 18.0 + 2.3, v * 18.0 + 5.1, octaves=3, seed=seed + 41)

            horiz_env = smoothstep(0.02, 0.20, u) * smoothstep(0.98, 0.80, u)
            vert_veil = smoothstep(depth_v, 0.0, v + (n1 - 0.5) * 0.22)
            veil = clamp(vert_veil * horiz_env * 0.66) * smoothstep(0.98, 0.72, v)
            grain = smoothstep(0.55, 0.85, n2) * veil * 0.34
            idx = row + px
            rime[idx] = clamp(max(rime[idx], veil * 0.76))
            crystal[idx] = clamp(max(crystal[idx], grain))


def build_corner_primary():
    rime, crystal = new_canvas()
    add_corner_rime_base(rime, crystal, seed=101, spread=0.76)

    # Sweeping main Eisblumen fronds fanning from top-left corner (0, 0)
    fronds = (
        # (x0, y0, angle_deg, length, curve, width, depth, strength, seed)
        (-2, -2, 42, 188, -0.26, 2.1, 2, 0.96, 11),
        (-2, 12, 22, 176, 0.28, 1.85, 2, 0.90, 23),
        (12, -2, 66, 168, -0.30, 1.85, 2, 0.90, 37),
        (46, -2, 52, 118, 0.22, 1.45, 2, 0.80, 53),
        (-2, 52, 34, 114, -0.24, 1.45, 2, 0.80, 71),
        (98, -2, 74, 82, -0.18, 1.25, 1, 0.72, 89),
        (-2, 102, 14, 78, 0.20, 1.25, 1, 0.72, 97),
    )
    for x0, y0, deg, length, curve, width, depth, strength, seed in fronds:
        draw_fern_frond(rime, crystal, x0, y0, deg * pi / 180.0, length, curve, width, depth, strength, seed)

    # Small frost rosettes nestled near the corner for delicate crystal sparkle
    draw_rosette(rime, crystal, 42, 44, 20, 6, 0.74, 131)
    draw_rosette(rime, crystal, 86, 28, 14, 6, 0.62, 149)
    draw_rosette(rime, crystal, 28, 88, 14, 6, 0.62, 163)
    return rime, crystal


def build_corner_secondary():
    rime, crystal = new_canvas()
    add_corner_rime_base(rime, crystal, seed=211, spread=0.72)

    fronds = (
        (-2, -2, 33, 182, 0.32, 2.0, 2, 0.94, 211),
        (-2, -2, 57, 174, -0.28, 1.9, 2, 0.92, 227),
        (26, -2, 36, 134, 0.26, 1.55, 2, 0.82, 241),
        (-2, 28, 54, 128, -0.24, 1.55, 2, 0.82, 257),
        (74, -2, 62, 96, -0.22, 1.30, 1, 0.74, 271),
        (-2, 76, 26, 92, 0.22, 1.30, 1, 0.74, 283),
        (124, -2, 82, 64, 0.16, 1.10, 1, 0.64, 293),
    )
    for x0, y0, deg, length, curve, width, depth, strength, seed in fronds:
        draw_fern_frond(rime, crystal, x0, y0, deg * pi / 180.0, length, curve, width, depth, strength, seed)

    draw_rosette(rime, crystal, 54, 32, 18, 6, 0.72, 311)
    draw_rosette(rime, crystal, 34, 64, 16, 6, 0.68, 331)
    return rime, crystal


def build_edge_rim():
    rime, crystal = new_canvas()
    add_edge_rime_base(rime, crystal, seed=401, depth_v=0.44)

    # Feathery sprigs creeping downward from the top screen border (v = 0)
    sprigs = (
        (46, -2, 74, 88, 0.26, 1.45, 2, 0.82, 419),
        (96, -2, 102, 108, -0.28, 1.65, 2, 0.88, 433),
        (134, -2, 78, 114, 0.24, 1.65, 2, 0.88, 449),
        (182, -2, 106, 96, -0.22, 1.50, 2, 0.82, 463),
        (214, -2, 114, 72, 0.18, 1.25, 1, 0.72, 479),
    )
    for x0, y0, deg, length, curve, width, depth, strength, seed in sprigs:
        draw_fern_frond(rime, crystal, x0, y0, deg * pi / 180.0, length, curve, width, depth, strength, seed)

    draw_rosette(rime, crystal, 118, 34, 15, 6, 0.66, 491)
    draw_rosette(rime, crystal, 168, 28, 13, 6, 0.60, 503)
    return rime, crystal


def build_tendril_spray():
    rime, crystal = new_canvas()
    add_edge_rime_base(rime, crystal, seed=601, depth_v=0.36)

    # Late-stage delicate branching Eisblumen spray reaching slightly further inward
    sprigs = (
        (128, -2, 92, 158, -0.24, 1.80, 2, 0.92, 613),
        (114, -2, 118, 126, 0.28, 1.55, 2, 0.84, 631),
        (142, -2, 64, 128, -0.28, 1.55, 2, 0.84, 647),
        (74, -2, 78, 92, 0.20, 1.30, 1, 0.72, 661),
        (184, -2, 104, 90, -0.20, 1.30, 1, 0.72, 677),
    )
    for x0, y0, deg, length, curve, width, depth, strength, seed in sprigs:
        draw_fern_frond(rime, crystal, x0, y0, deg * pi / 180.0, length, curve, width, depth, strength, seed)

    draw_rosette(rime, crystal, 98, 48, 16, 6, 0.70, 691)
    draw_rosette(rime, crystal, 156, 44, 15, 6, 0.68, 709)
    return rime, crystal


def shade_frost(rime_val, crystal_val):
    """Shade (rime, crystal) into high-contrast RGBA for BLEND mode.

    - Rime/shadow base uses a cool glacial slate-blue (0.34, 0.56, 0.76) so frosted edges
      and crystal shadows remain clearly readable even against pure white snow.
    - Crystalline ridges lift sharply to crisp glacial white (0.93, 0.98, 1.00) so the
      Eisblumen sparkle against dark rocks, trees, and night skies.
    """
    r_v = clamp(rime_val)
    c_v = clamp(crystal_val)
    alpha = clamp(max(r_v * 0.78, c_v * 0.96) + r_v * c_v * 0.14)
    if alpha <= 0.002:
        return 0.0, 0.0, 0.0, 0.0

    # Blend from cool glacial blue-slate (visible on white snow) to bright crystalline ice-white
    hi = smoothstep(0.14, 0.88, c_v)
    r = 0.34 + (0.93 - 0.34) * hi
    g = 0.57 + (0.98 - 0.57) * hi
    b = 0.78 + (1.00 - 0.78) * hi
    return r, g, b, alpha


def write_tga(path):
    tiles = (
        (0, 0, build_corner_primary()),
        (1, 0, build_corner_secondary()),
        (0, 1, build_edge_rim()),
        (1, 1, build_tendril_spray()),
    )
    # Uncompressed 32-bit BGRA TGA with top-left origin (descriptor 0x28 = 8-bit alpha + top-left).
    header = pack("<BBBHHBHHHHBB", 0, 0, 2, 0, 0, 0, 0, 0, SIZE, SIZE, 32, 0x28)
    data = bytearray(SIZE * SIZE * 4)

    for tx, ty, (rime, crystal) in tiles:
        ox = tx * TILE
        oy = ty * TILE
        for py in range(TILE):
            row_in = py * TILE
            row_out = (oy + py) * SIZE + ox
            for px in range(TILE):
                r, g, b, a = shade_frost(rime[row_in + px], crystal[row_in + px])
                ai = int(round(clamp(a) * 255))
                idx = (row_out + px) * 4
                if ai == 0:
                    data[idx] = 0
                    data[idx + 1] = 0
                    data[idx + 2] = 0
                    data[idx + 3] = 0
                else:
                    data[idx] = int(round(clamp(b) * 255))
                    data[idx + 1] = int(round(clamp(g) * 255))
                    data[idx + 2] = int(round(clamp(r) * 255))
                    data[idx + 3] = ai

    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(header + bytes(data))


if __name__ == "__main__":
    write_tga(TARGET)
    print(f"Wrote {TARGET} ({TARGET.stat().st_size} bytes)")
