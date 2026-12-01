#!/usr/bin/env python3
"""Build Media/GuidingWindDragon.tga (1024x512 RGBA, 4x2 grid of 256x256 tiles) for Sturmdrache:

  Row 0 (v = 0.00..0.50):
    (0, 0) Sculpted Elemental Wind-Dragon Head (+x = snout, swept horns, glowing eyes, cloud mane)
    (1, 0) Articulated Wind-Scale Body Segment (+x = forward, luminous dorsal ridge & chevron scales)
    (2, 0) Swept Elemental Wind-Wing (left pinion; right mirrors via flipped V texcoord)
    (3, 0) Whip-Like Feathered Tail Plume (+x = attachment, forked wind-streamers trailing -x)
  Row 1 (v = 0.50..1.00):
    (0, 1) Volumetric Billowing Storm-Cloud Puff (multi-octave FBM cumulus mist)
    (1, 1) Sonic Wind-Shockwave Ring (turbulent concentric air-vortex ring)
    (2, 1) Electric Storm-Node / Plasma Flare (4-way crisp lightning spark)
    (3, 1) Horizon Tempest Flash / Sky-Rift Glow (directional burst + soft storm halo)

Pure Python standard library (zero external dependencies). Uncompressed 32-bit BGRA TGA,
top-left origin (descriptor 0x28).
"""
from math import atan2, cos, exp, floor, hypot, pi, sin, sqrt
from pathlib import Path
from struct import pack

TILE = 256
COLS, ROWS = 4, 2
W, H = TILE * COLS, TILE * ROWS
TARGET = Path(__file__).resolve().parents[1] / "Media" / "GuidingWindDragon.tga"

# Deterministic value-noise table for organic cloud wisps and wind-scale texture.
_PERM = [((i * 1103515245 + 12345) >> 16) & 255 for i in range(512)]
_VAL = [(((i * 2246822519) ^ (i * 3266489917)) & 65535) / 65535.0 for i in range(256)]


def clamp(v, lo=0.0, hi=1.0):
    return lo if v < lo else (hi if v > hi else v)


def smoothstep(a, b, x):
    t = clamp((x - a) / (b - a))
    return t * t * (3.0 - 2.0 * t)


def vnoise(x, y):
    xi = floor(x)
    yi = floor(y)
    xf = x - xi
    yf = y - yi
    u = xf * xf * (3.0 - 2.0 * xf)
    v = yf * yf * (3.0 - 2.0 * yf)
    x0 = xi & 255
    y0 = yi & 255
    x1 = (x0 + 1) & 255
    y1 = (y0 + 1) & 255
    aa = _VAL[_PERM[x0 + _PERM[y0]]]
    ba = _VAL[_PERM[x1 + _PERM[y0]]]
    ab = _VAL[_PERM[x0 + _PERM[y1]]]
    bb = _VAL[_PERM[x1 + _PERM[y1]]]
    return (aa + (ba - aa) * u) + ((ab + (bb - ab) * u) - (aa + (ba - aa) * u)) * v


def fbm(x, y):
    return (
        0.54 * vnoise(x, y)
        + 0.30 * vnoise(x * 2.13 + 7.1, y * 2.13 + 3.7)
        + 0.16 * vnoise(x * 4.31 + 13.4, y * 4.31 + 9.2)
    )


def dist_seg(px, py, ax, ay, bx, by):
    vx, vy = bx - ax, by - ay
    wx, wy = px - ax, py - ay
    c1 = vx * wx + vy * wy
    if c1 <= 0.0:
        return hypot(px - ax, py - ay), 0.0
    c2 = vx * vx + vy * vy
    if c2 <= c1:
        return hypot(px - bx, py - by), 1.0
    t = c1 / c2
    return hypot(px - (ax + t * vx), py - (ay + t * vy)), t


def tile_dragon_head(nx, ny):
    """(0,0) Sculpted elemental wind-dragon head facing +x (top-3/4 mythic silhouette)."""
    ay = abs(ny)
    edge = (1.0 - smoothstep(0.84, 0.96, abs(nx))) * (1.0 - smoothstep(0.84, 0.96, ay))
    if edge <= 0.0:
        return 0.0, 0.0, 0.0, 0.0

    # Sleek tapered dragon skull + snout profile along x in [-0.45, +0.86].
    snout_t = clamp((nx + 0.42) / 1.28)
    # Width swells at cheekbones (x ~ -0.05), tapers sharply to fierce pointed snout (+0.85).
    half_w = 0.04 + 0.34 * sin(clamp(snout_t, 0.0, 1.0) * pi) ** 0.72 * (1.0 - 0.32 * snout_t)
    if nx < -0.42:
        half_w = 0.24 * exp(-((nx + 0.42) / 0.34) ** 2)
    skull_d = ay / max(0.02, half_w)
    skull = (1.0 - smoothstep(0.68, 1.06, skull_d)) * smoothstep(-0.78, -0.25, nx) * (1.0 - smoothstep(0.76, 0.90, nx))

    # Swept-back majestic storm-horns curving from brow (0.04, 0.14) back to (-0.82, 0.54).
    d_h1, t_h1 = dist_seg(nx, ay, 0.08, 0.12, -0.34, 0.32)
    d_h2, t_h2 = dist_seg(nx, ay, -0.34, 0.32, -0.82, 0.48)
    w_h1 = 0.072 * (1.0 - 0.35 * t_h1)
    w_h2 = 0.047 * (1.0 - 0.78 * t_h2)
    horn = max(
        1.0 - smoothstep(w_h1 * 0.55, w_h1 * 1.15, d_h1),
        1.0 - smoothstep(w_h2 * 0.45, w_h2 * 1.10, d_h2),
    )

    # Secondary swept cheek-fins / wind-crests fanning behind the jaw.
    d_c1, t_c1 = dist_seg(nx, ay, -0.05, 0.22, -0.68, 0.64)
    w_c1 = 0.068 * (1.0 - 0.75 * t_c1)
    crest = (1.0 - smoothstep(w_c1 * 0.4, w_c1 * 1.25, d_c1)) * 0.78

    # Flowing cloud-mane strands streaming off the back of the head (-x).
    mane = 0.0
    if nx < 0.05:
        n_m = fbm(nx * 4.5 + 1.2, ny * 6.0 + 2.4)
        mane_env = exp(-((ay / (0.34 + 0.24 * clamp(-nx, 0.0, 1.0))) ** 2))
        mane_x = smoothstep(-0.92, -0.28, nx) * (1.0 - smoothstep(-0.10, 0.12, nx))
        mane = mane_env * mane_x * (0.45 + 0.55 * n_m) * 0.82

    # Bright luminous dorsal nasal ridge down the centerline.
    ridge = exp(-((ay / 0.065) ** 2)) * smoothstep(-0.35, 0.10, nx) * (1.0 - smoothstep(0.62, 0.84, nx))

    # Fierce glowing slanted dragon eyes near (0.20, +/- 0.13).
    ex = (nx - 0.20) * 0.92 + (ay - 0.13) * 0.38
    ey = -(nx - 0.20) * 0.38 + (ay - 0.13) * 0.92
    eye_d = hypot(ex / 0.105, ey / 0.036)
    eye = exp(-eye_d * eye_d * 2.4)
    eye_glow = exp(-eye_d * eye_d * 0.55) * 0.55

    # Sculpted shading: bright wind-lit rim & crest, deeper translucent storm body, blazing eyes.
    n_tex = fbm(nx * 5.2 + 3.0, ny * 5.2 + 1.5)
    body = clamp(max(skull, horn * 0.96, crest * 0.85, mane))
    alpha = clamp((body * (0.86 + 0.14 * n_tex) + eye_glow * 0.55) * edge)
    if alpha < 0.002:
        return 0.0, 0.0, 0.0, 0.0

    # Luminance variation so vertex coloring keeps rich 3D depth (bright ridge/horns/eyes, shaded core).
    rim = clamp(1.0 - abs(skull_d - 0.78) * 2.6) * skull * 0.32
    lum = clamp(0.64 + 0.24 * ridge + 0.22 * horn + rim + 0.16 * n_tex + 0.55 * eye)
    r = clamp(lum * (0.94 + 0.06 * eye))
    g = clamp(lum * (0.98 + 0.02 * eye))
    b = clamp(lum * 1.04)
    return r, g, b, alpha


def tile_body_segment(nx, ny):
    """(1,0) Articulated wind-scale body segment (+x = forward) for seamless overlapping spine."""
    ay = abs(ny)
    r2 = (nx / 0.88) ** 2 + (ay / 0.72) ** 2
    if r2 >= 1.0:
        return 0.0, 0.0, 0.0, 0.0

    # Smooth oval wind-body envelope with soft cloud edges.
    env = (1.0 - smoothstep(0.32, 1.0, sqrt(r2)))
    # Chevron wind-scales sweeping backward (-x) from the dorsal ridge.
    chev = 0.5 + 0.5 * cos((nx * 10.5 + ay * 9.5) * pi * 0.5)
    n_flow = fbm(nx * 4.0 + 4.1, ny * 5.5 + 2.2)
    # Bright glowing dorsal spine crest along ny = 0.
    spine = exp(-((ay / 0.14) ** 2)) * (1.0 - smoothstep(0.45, 0.88, abs(nx)))
    # Subtle misty flanks.
    flank_mist = env * (0.72 + 0.28 * n_flow)

    alpha = clamp(flank_mist * (0.80 + 0.20 * chev) + spine * 0.25)
    lum = clamp(0.58 + 0.36 * spine + 0.18 * chev * env + 0.14 * n_flow)
    return clamp(lum * 0.94), clamp(lum * 0.98), clamp(lum * 1.05), alpha


def tile_wind_wing(nx, ny):
    """(2,0) Sculpted elemental left wind-wing: shoulder near (0.20, -0.78), sweeps up (+y) & back (-x)."""
    edge = (1.0 - smoothstep(0.86, 0.97, abs(nx))) * (1.0 - smoothstep(0.86, 0.97, abs(ny)))
    if edge <= 0.0:
        return 0.0, 0.0, 0.0, 0.0

    # Luminous leading wing-arm arch from shoulder (0.28, -0.76) -> elbow (0.36, -0.05) -> tip (-0.28, 0.84).
    d1, t1 = dist_seg(nx, ny, 0.28, -0.76, 0.36, -0.06)
    d2, t2 = dist_seg(nx, ny, 0.36, -0.06, -0.24, 0.82)
    arm1 = 1.0 - smoothstep(0.03, 0.095 * (1.0 - 0.2 * t1), d1)
    arm2 = 1.0 - smoothstep(0.025, 0.082 * (1.0 - 0.55 * t2), d2)
    arm = max(arm1, arm2)

    # 6 sweeping elemental pinion feathers fanning backward (-x) from the wing arch.
    feathers = 0.0
    for i in range(6):
        f = i / 5.0
        # Anchor along the leading arch
        if f < 0.35:
            u = f / 0.35
            ax = 0.28 + 0.08 * u
            ay = -0.70 + 0.62 * u
        else:
            u = (f - 0.35) / 0.65
            ax = 0.36 - 0.56 * u
            ay = -0.06 + 0.84 * u
        # Swept-back feather tip
        bx = ax - (0.62 + 0.34 * sin(f * pi))
        by = ay - (0.26 - 0.42 * f)
        df, tf = dist_seg(nx, ny, ax, ay, bx, by)
        fw = (0.045 + 0.055 * sin(tf * pi)) * (1.0 - 0.25 * tf)
        # Tapered feather blade + bright central quill
        blade = 1.0 - smoothstep(fw * 0.35, fw * 1.25, df)
        quill = exp(-((df / (fw * 0.32)) ** 2)) * (1.0 - 0.5 * tf) * 0.45
        feathers = max(feathers, clamp(blade * (0.85 - 0.22 * tf) + quill))

    # Translucent wind-membrane webbing between the feathers.
    n_w = fbm(nx * 4.5 + 8.3, ny * 4.5 + 1.9)
    web = clamp(feathers * 0.85 + arm) * (0.82 + 0.18 * n_w)
    alpha = clamp(web * edge)
    if alpha < 0.002:
        return 0.0, 0.0, 0.0, 0.0

    lum = clamp(0.68 + 0.32 * arm + 0.16 * n_w)
    return clamp(lum * 0.94), clamp(lum * 0.98), clamp(lum * 1.04), alpha


def tile_tail_plume(nx, ny):
    """(3,0) Flowing forked cloud-plume tail fin (+x = attachment, trails toward -x)."""
    ay = abs(ny)
    edge = (1.0 - smoothstep(0.86, 0.97, abs(nx))) * (1.0 - smoothstep(0.86, 0.97, ay))
    if edge <= 0.0:
        return 0.0, 0.0, 0.0, 0.0

    # Central tapered plume + two graceful forked outer wind-ribbons.
    d_mid, t_mid = dist_seg(nx, ny, 0.78, 0.0, -0.82, 0.0)
    w_mid = 0.04 + 0.18 * sin(t_mid * pi) ** 0.8 * (1.0 - 0.45 * t_mid)
    mid = 1.0 - smoothstep(w_mid * 0.30, w_mid * 1.15, d_mid)

    # Forked outer streamers curving gracefully outward as they trail back.
    fork_y = 0.26 * (clamp((0.65 - nx) / 1.45, 0.0, 1.0) ** 1.35)
    d_fork = abs(ay - fork_y)
    fork_env = smoothstep(-0.88, -0.20, nx) * (1.0 - smoothstep(0.45, 0.80, nx))
    fork = exp(-((d_fork / 0.068) ** 2)) * fork_env * 0.85

    n_p = fbm(nx * 5.0 + 2.7, ny * 6.0 + 5.1)
    alpha = clamp(max(mid, fork) * (0.76 + 0.24 * n_p) * edge)
    lum = clamp(0.66 + 0.30 * exp(-((d_mid / 0.055) ** 2)) * mid + 0.18 * fork)
    return clamp(lum * 0.95), clamp(lum * 0.98), clamp(lum * 1.04), alpha


def tile_storm_cloud(nx, ny):
    """(0,1) Volumetric billowing storm-cloud puff with soft FBM cumulus texture."""
    r = hypot(nx, ny)
    if r >= 0.96:
        return 0.0, 0.0, 0.0, 0.0
    edge = 1.0 - smoothstep(0.55, 0.96, r)
    n1 = fbm(nx * 2.8 + 3.4, ny * 2.8 + 6.1)
    n2 = fbm(nx * 5.4 + 9.2, ny * 5.4 + 1.7)
    # Multi-lobe cumulus density
    lobe = exp(-r * r * 2.6) * (0.65 + 0.35 * n1)
    wisp = exp(-r * r * 1.5) * (n2 ** 1.4) * 0.45
    alpha = clamp((lobe + wisp) * edge * 0.82)
    lum = clamp(0.76 + 0.24 * n1 - 0.12 * ny)
    return clamp(lum * 0.95), clamp(lum * 0.98), clamp(lum * 1.03), alpha


def tile_shockwave_ring(nx, ny):
    """(1,1) Crisp concentric sonic wind-shockwave ring with turbulent shear streaks."""
    r = hypot(nx, ny)
    if r >= 0.96 or r <= 0.18:
        return 0.0, 0.0, 0.0, 0.0
    ang = atan2(ny, nx)
    edge = 1.0 - smoothstep(0.84, 0.96, r)

    # Primary sharp shock front at r = 0.72 + trailing secondary ripple at r = 0.56.
    turbulence = 0.025 * sin(5.0 * ang + 1.1) + 0.014 * cos(9.0 * ang - 0.7)
    d1 = abs(r - (0.72 + turbulence))
    ring1 = exp(-((d1 / 0.042) ** 2))
    ring1_glow = exp(-((d1 / 0.115) ** 2)) * 0.44

    d2 = abs(r - (0.54 - turbulence * 0.7))
    ring2 = exp(-((d2 / 0.028) ** 2)) * 0.55

    # Circumferential wind-shear streaks along the ring
    shear = 0.72 + 0.28 * cos(6.0 * ang + r * 8.0)
    alpha = clamp((ring1 + ring1_glow + ring2) * shear * edge)
    return 1.0, 1.0, 1.0, alpha


def tile_electric_node(nx, ny):
    """(2,1) Intense plasma lightning spark with crisp 4-way diffraction spikes."""
    r = hypot(nx, ny)
    if r >= 0.95:
        return 0.0, 0.0, 0.0, 0.0
    edge = 1.0 - smoothstep(0.70, 0.95, r)
    core = exp(-r * r * 42.0)
    halo = exp(-r * r * 6.5) * 0.55
    spike_x = exp(-abs(ny) * 26.0) * exp(-abs(nx) * 3.2) * 0.85
    spike_y = exp(-abs(nx) * 26.0) * exp(-abs(ny) * 3.2) * 0.85
    diag = exp(-abs(nx - ny) * 22.0) * exp(-r * 5.0) * 0.35 + exp(-abs(nx + ny) * 22.0) * exp(-r * 5.0) * 0.35
    alpha = clamp((core + halo + spike_x + spike_y + diag) * edge)
    return 1.0, 1.0, 1.0, alpha


def tile_tempest_flash(nx, ny):
    """(3,1) Dramatic horizon sky-rift glow with sweeping horizontal flare & soft bloom."""
    r = hypot(nx, ny)
    if r >= 0.96:
        return 0.0, 0.0, 0.0, 0.0
    edge = 1.0 - smoothstep(0.68, 0.96, r)
    bloom = exp(-r * r * 3.2) * 0.72
    core = exp(-r * r * 18.0) * 0.85
    anamorphic = exp(-((ny / 0.09) ** 2)) * exp(-((nx / 0.62) ** 2)) * 0.65
    alpha = clamp((bloom + core + anamorphic) * edge)
    return 1.0, 1.0, 1.0, alpha


def main():
    buf = bytearray(W * H * 4)
    tiles = (
        (0, 0, tile_dragon_head),
        (1, 0, tile_body_segment),
        (2, 0, tile_wind_wing),
        (3, 0, tile_tail_plume),
        (0, 1, tile_storm_cloud),
        (1, 1, tile_shockwave_ring),
        (2, 1, tile_electric_node),
        (3, 1, tile_tempest_flash),
    )
    inv_half = 2.0 / (TILE - 1)

    for tx, ty, fn in tiles:
        ox = tx * TILE
        oy = ty * TILE
        for py in range(TILE):
            ny = 1.0 - py * inv_half
            row_offset = ((oy + py) * W + ox) * 4
            for px in range(TILE):
                nx = px * inv_half - 1.0
                r, g, b, a = fn(nx, ny)
                idx = row_offset + px * 4
                buf[idx] = int(b * 255.0 + 0.5)
                buf[idx + 1] = int(g * 255.0 + 0.5)
                buf[idx + 2] = int(r * 255.0 + 0.5)
                buf[idx + 3] = int(a * 255.0 + 0.5)

    header = pack("<BBBHHBHHHHBB", 0, 0, 2, 0, 0, 0, 0, 0, W, H, 32, 0x28)
    TARGET.write_bytes(header + bytes(buf))
    print(f"Wrote {TARGET} ({len(buf) + len(header)} bytes)")


if __name__ == "__main__":
    main()
