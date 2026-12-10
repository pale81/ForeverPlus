#!/usr/bin/env python3
"""Build the window-frost Eisblumen for the cold climate reaction as three layers, and
Media/WorldReactionsFrostMask.tga: the growth-front mask that reveals them.

Layers (drawn on top of each other in game, each revealed by its own growth mask, so thin
lines grow first and only later fill in into feathers and frost):
  Media/WorldReactionsFrostStems.tga: the main crystal lines.
  Media/WorldReactionsFrostBarbs.tga: barbs and sub-barbs of the feathers.
  Media/WorldReactionsFrostVeil.tga:  hoar frost, rime band and the milky veil.

Each is 1024x1024 RGBA, RLE-compressed TGA, drawn with BLEND, with four 512x512 tiles:
  (0, 0) u=0.0..0.5, v=0.0..0.5: corner frost anchored at the top-left corner (0, 0).
  (1, 0) u=0.5..1.0, v=0.0..0.5: second corner variant, also anchored at (0, 0).
  (0, 1) u=0.0..0.5, v=0.5..1.0: frost along the top edge (v = 0), fading out left/right.
  (1, 1) u=0.5..1.0, v=0.5..1.0: late, deeper reaching feathers from the top edge.

How it aims to look like real window frost instead of a sticker:
  - Crystals grow as dendrites: curved main stems with feather barbs at ~60 degrees and
    smaller sub-barbs; every branch stops when it runs into another one, so feathers pack
    against each other with clear glass in between.
  - Thin white crystal lines with a narrow, faint dark refraction fringe (readable on snow)
    instead of a wide coloured halo.
  - Fine granular hoar frost and a denser rime band right at the screen border; the glass
    right around the crystals stays clearer (the crystals took the moisture).
  - The edge tiles are stretched horizontally in game (aspect in COLD_FROST_SPECS of
    Modules/WorldReactionsClimate.lua); they are drawn on a wider canvas and squeezed so
    the crystals appear undistorted on screen.

Growth mask (512x512, RLE): a disc with a ragged, grainy rim. In game its centre sits on
the corner/edge a frost piece grows from and it is enlarged over time, so a creeping frost
front uncovers the crystals instead of the whole picture zooming in. Opaque for radius
< MASK_FULL_RADIUS (share of the half size), transparent near the border.
"""
import random
from math import cos, exp, floor, hypot, pi, sin
from pathlib import Path
from struct import pack

SIZE = 1024
TILE = 512
MEDIA = Path(__file__).resolve().parent.parent / "Media"
LAYER_TARGETS = (
    MEDIA / "WorldReactionsFrostStems.tga",
    MEDIA / "WorldReactionsFrostBarbs.tga",
    MEDIA / "WorldReactionsFrostVeil.tga",
)
MASK_TARGET = MEDIA / "WorldReactionsFrostMask.tga"
MASK_SIZE = 512
# Must match FROST_MASK_FULL_RADIUS in Modules/WorldReactionsClimate.lua.
MASK_FULL_RADIUS = 0.56

# Must match the aspect values in COLD_FROST_SPECS (Modules/WorldReactionsClimate.lua).
ASPECT_CORNER = 1.0
ASPECT_EDGE = 1.75
ASPECT_TENDRIL = 1.15

STEP = 2.0          # growth step in canvas pixels
CELL = 2.0          # collision grid cell size
FIELD_STEP = 4      # resolution of the precomputed frost field
DEG = pi / 180.0

COLOR_CORE = (0.97, 0.99, 1.00)
COLOR_FRINGE = (0.36, 0.44, 0.52)
COLOR_HAZE = (0.86, 0.90, 0.95)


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
    top = a + (b - a) * ux
    return top + ((c + (d - c) * ux) - top) * uy


def fbm(x, y, octaves, seed):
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


class Canvas:
    """Float buffers for one tile on a (possibly wider) virtual canvas."""

    def __init__(self, aspect, field_fn, seed):
        self.w = int(round(TILE * aspect))
        self.h = TILE
        self.aspect = aspect
        n = self.w * self.h
        # Per layer: 0 = main stems, 1 = barbs and sub-barbs
        self.core = ([0.0] * n, [0.0] * n)
        self.fringe = ([0.0] * n, [0.0] * n)
        self.seed = seed
        # Coarse frost field (how far frost can reach), bilinearly sampled.
        self.fw = self.w // FIELD_STEP + 2
        self.fh = self.h // FIELD_STEP + 2
        self.fgrid = [
            field_fn(gx * FIELD_STEP, gy * FIELD_STEP, self.w, self.h, seed)
            for gy in range(self.fh) for gx in range(self.fw)
        ]

    def field(self, x, y):
        gx = clamp(x / FIELD_STEP, 0.0, self.fw - 1.001)
        gy = clamp(y / FIELD_STEP, 0.0, self.fh - 1.001)
        ix = int(gx)
        iy = int(gy)
        fx = gx - ix
        fy = gy - iy
        g = self.fgrid
        i = iy * self.fw + ix
        top = g[i] + (g[i + 1] - g[i]) * fx
        bot = g[i + self.fw] + (g[i + self.fw + 1] - g[i + self.fw]) * fx
        return top + (bot - top) * fy

    def all_core(self):
        stems, barbs = self.core
        return [a if a > b else b for a, b in zip(stems, barbs)]

    def stamp(self, x0, y0, x1, y1, r0, r1, bright, layer):
        """Anti-aliased tapered crystal segment plus its thin refraction fringe."""
        dx = x1 - x0
        dy = y1 - y0
        len2 = dx * dx + dy * dy
        if len2 < 1e-6:
            return
        inv = 1.0 / len2
        pad = max(r0, r1) + 3.0
        w = self.w
        min_x = max(0, int(min(x0, x1) - pad))
        max_x = min(w - 1, int(max(x0, x1) + pad) + 1)
        min_y = max(0, int(min(y0, y1) - pad))
        max_y = min(self.h - 1, int(max(y0, y1) + pad) + 1)
        core = self.core[layer]
        fringe = self.fringe[layer]
        for py in range(min_y, max_y + 1):
            vy = py + 0.5 - y0
            row = py * w
            for px in range(min_x, max_x + 1):
                vx = px + 0.5 - x0
                t = (vx * dx + vy * dy) * inv
                if t < 0.0:
                    t = 0.0
                elif t > 1.0:
                    t = 1.0
                dist = hypot(vx - dx * t, vy - dy * t)
                rad = r0 + (r1 - r0) * t
                if dist > rad + 2.6:
                    continue
                idx = row + px
                c = smoothstep(rad + 0.75, rad - 0.55, dist) * bright
                if c > core[idx]:
                    core[idx] = c
                f = smoothstep(rad + 2.6, rad + 0.9, dist) * bright
                if f > fringe[idx]:
                    fringe[idx] = f


class Branch:
    __slots__ = ("x", "y", "ang", "curv", "length", "travel", "width", "bright",
                 "gen", "bid", "parent", "next_spawn", "stop", "start", "side")

    def __init__(self, x, y, ang, length, gen, width, bright, curv, stop, parent, start=0, side=1.0):
        self.x = x
        self.y = y
        self.ang = ang
        self.length = length
        self.gen = gen
        self.width = width
        self.bright = bright
        self.curv = curv
        self.stop = stop
        self.parent = parent
        self.start = start
        self.side = side
        self.travel = 0.0
        self.next_spawn = 0.0
        self.bid = 0


# Window frost reads as ice (not as plant leaves) when the feathers are small, many,
# nearly straight and crystalline: barbs at the hexagonal ~60 degrees with a second level
# of sub-barbs, growing from many nucleation spots in all directions and overlapping.
# Per generation: barb spacing range, barb length as share of the parent length, chance
# of a barb on the dominant / the other side, angle range in degrees, width and
# brightness factors.
SPACING = ((2.0, 3.2), (2.4, 3.8))
BARB_FRAC = (0.38, 0.40)
SIDE_CHANCE = ((0.95, 0.75), (0.85, 0.60))
BARB_ANGLE = ((54.0, 66.0), (54.0, 66.0))
BARB_WIDTH = (0.62, 0.72)
BARB_BRIGHT = (0.82, 0.82)
MAX_GEN = 2


class Grower:
    def __init__(self, canvas, seed):
        self.cv = canvas
        self.rng = random.Random(seed)
        self.gw = int(canvas.w / CELL) + 2
        self.gh = int(canvas.h / CELL) + 2
        self.grid = [0] * (self.gw * self.gh)
        self.pending = []
        self.next_id = 1
        self.parent_of = [0]

    def add_stem(self, x, y, ang, length, width=1.35, bright=1.0, start=0):
        rng = self.rng
        turn = -1.0 if rng.random() < 0.5 else 1.0
        curv = turn * (0.0005 + rng.random() * 0.0030)
        # Barbs sit on the convex side, opposite to the turning direction.
        b = Branch(x, y, ang, length, 0, width * 0.72, bright,
                   curv, 0.04 + rng.random() * 0.16, 0, start, -turn)
        self.pending.append(b)

    def _cell(self, x, y):
        cx = int(x / CELL)
        cy = int(y / CELL)
        if cx < 0 or cy < 0 or cx >= self.gw or cy >= self.gh:
            return -1
        return cy * self.gw + cx

    def _blocked(self, b, x, y):
        idx = self._cell(x, y)
        if idx < 0:
            return False
        occ = self.grid[idx]
        if occ == 0 or occ == b.bid or occ == b.parent:
            return False
        # Own barbs and sibling barbs run alongside; only foreign crystals stop growth.
        owner_parent = self.parent_of[occ]
        return owner_parent != b.bid and owner_parent != b.parent

    def _mark(self, b, x, y):
        cx = int(x / CELL)
        cy = int(y / CELL)
        gw = self.gw
        for oy in (-1, 0, 1):
            yy = cy + oy
            if yy < 0 or yy >= self.gh:
                continue
            for ox in (-1, 0, 1):
                xx = cx + ox
                if 0 <= xx < gw:
                    self.grid[yy * gw + xx] = b.bid

    def _advance(self, b, born):
        rng = self.rng
        cv = self.cv
        if b.travel >= b.length:
            return False
        b.ang += b.curv * STEP + (rng.random() - 0.5) * (0.05 if b.gen == 0 else 0.03)
        ca = cos(b.ang)
        sa = sin(b.ang)
        nx = b.x + ca * STEP
        ny = b.y + sa * STEP
        if nx < -12 or ny < -12 or nx > cv.w + 12 or ny > cv.h + 12:
            return False
        f = cv.field(nx, ny)
        if f < b.stop:
            return False
        if b.travel > 3.0:
            look = 1.2 + b.width
            if self._blocked(b, nx + ca * look, ny + sa * look) or \
                    self._blocked(b, nx + ca * (look + 1.6), ny + sa * (look + 1.6)):
                return False
        t = b.travel / b.length
        taper = 1.0 - 0.55 * t
        r0 = max(0.3, b.width * taper)
        r1 = max(0.3, b.width * (1.0 - 0.55 * min(1.0, t + STEP / b.length)))
        fade = 0.55 + 0.45 * smoothstep(b.stop, b.stop + 0.3, f)
        cv.stamp(b.x, b.y, nx, ny, r0, r1, b.bright * fade, 0 if b.gen == 0 else 1)
        self._mark(b, nx, ny)
        b.x = nx
        b.y = ny
        b.travel += STEP

        if b.gen < MAX_GEN and b.travel >= b.next_spawn:
            lo, hi = SPACING[b.gen]
            b.next_spawn = b.travel + lo + rng.random() * (hi - lo)
            env = smoothstep(0.0, 0.08, t) * (1.0 - t) ** 0.5
            gen = b.gen
            for side in (b.side, -b.side):
                dominant = side == b.side
                if rng.random() > SIDE_CHANCE[gen][0 if dominant else 1]:
                    continue
                clen = b.length * BARB_FRAC[gen] * env * (0.6 + 0.6 * rng.random())
                if not dominant:
                    clen *= 0.8
                if clen < 3.0:
                    continue
                lo_a, hi_a = BARB_ANGLE[gen]
                ang = b.ang + side * (lo_a + (hi_a - lo_a) * rng.random()) * DEG
                # Crystal barbs stay nearly straight.
                curl = (rng.random() - 0.5) * 0.002
                born.append(Branch(
                    nx, ny, ang, clen, gen + 1,
                    b.width * BARB_WIDTH[gen], b.bright * BARB_BRIGHT[gen] * (0.8 + 0.2 * rng.random()),
                    curl, b.stop + rng.random() * 0.05, b.bid, 0, side))
            # Occasional fork of a main stem into a second feather (fan-shaped growth).
            if b.gen == 0 and 0.12 < t < 0.7 and rng.random() < 0.05:
                side = -1.0 if rng.random() < 0.5 else 1.0
                rest = (b.length - b.travel) * (0.6 + 0.35 * rng.random())
                fork = Branch(nx, ny, b.ang + side * (18.0 + 20.0 * rng.random()) * DEG,
                              rest, 0, b.width * 0.85, b.bright * 0.95,
                              b.curv * (0.6 + 0.8 * rng.random()), b.stop, b.bid, 0, b.side)
                born.append(fork)
        return True

    def _register(self, b):
        b.bid = self.next_id
        self.next_id += 1
        self.parent_of.append(b.parent)

    def grow(self):
        rnd = 0
        active = []
        pending = sorted(self.pending, key=lambda br: br.start)
        while active or pending:
            while pending and pending[0].start <= rnd:
                b = pending.pop(0)
                self._register(b)
                active.append(b)
            born = []
            survivors = []
            # Alternate the processing order so no stem always wins collisions.
            order = active if rnd % 2 == 0 else reversed(active)
            for b in order:
                if self._advance(b, born):
                    survivors.append(b)
            for b in born:
                self._register(b)
            active = survivors + born
            rnd += 1


# --- Frost fields: >0 where frost can grow, falling off away from the screen border ---

def corner_field(reach):
    def fn(x, y, w, h, seed):
        n = fbm(x / 95.0, y / 95.0, 3, seed)
        n2 = fbm(x / 38.0 + 7.1, y / 38.0 + 3.3, 2, seed + 5)
        d_corner = hypot(x, y) / (TILE * reach)
        d_edge = min(x, y) / (TILE * reach * 0.34)
        along = max(x, y) / (TILE * 0.92)
        f = max(1.0 - d_corner, 0.85 * (1.0 - d_edge) * (1.0 - along))
        f += (n - 0.5) * 0.5 + (n2 - 0.5) * 0.16
        f *= smoothstep(0.97 * w, 0.78 * w, x) * smoothstep(0.97 * h, 0.78 * h, y)
        return f
    return fn


def edge_field(depth, center_weight):
    def fn(x, y, w, h, seed):
        n = fbm(x / 95.0, y / 95.0, 3, seed)
        n2 = fbm(x / 38.0 + 2.3, y / 38.0 + 5.1, 2, seed + 9)
        u = x / w
        reach = depth * (1.0 - center_weight + center_weight * exp(-((u - 0.5) / 0.22) ** 2))
        f = 1.0 - y / (h * reach) + (n - 0.5) * 0.55 + (n2 - 0.5) * 0.16
        f *= smoothstep(0.01 * w, 0.20 * w, x) * smoothstep(0.99 * w, 0.80 * w, x)
        f *= smoothstep(0.97 * h, 0.78 * h, y)
        return f
    return fn


def seed_spots(g, rng, cv, count, min_field, arm_len, start_lo, start_hi):
    """Nucleation spots on the glass (dust, scratches): small stars of frost feathers."""
    placed = 0
    tries = 0
    while placed < count and tries < count * 40:
        tries += 1
        x = rng.uniform(0.0, cv.w)
        y = rng.uniform(0.0, cv.h)
        if cv.field(x, y) < min_field:
            continue
        placed += 1
        arms = rng.randint(3, 6)
        base = rng.uniform(0.0, 2.0 * pi)
        start = int(rng.uniform(start_lo, start_hi))
        for i in range(arms):
            ang = base + 2.0 * pi * i / arms + rng.uniform(-0.35, 0.35)
            g.add_stem(x, y, ang, arm_len * rng.uniform(0.45, 1.0), width=rng.uniform(0.9, 1.2),
                       bright=rng.uniform(0.65, 1.0), start=start + int(rng.uniform(0, 12)))


def seed_corner(g, rng, cv, reach):
    span = TILE * reach
    # Stems from the very corner
    for _ in range(3):
        ang = (45.0 + rng.uniform(-30.0, 30.0)) * DEG
        g.add_stem(-2.0, -2.0, ang, span * rng.uniform(0.45, 0.7), width=1.4)
    # Stems from the top and left border, leaning away from the corner
    for horizontal in (True, False):
        pos = rng.uniform(10.0, 30.0)
        while pos < span * 0.95:
            k = pos / span
            # Near the corner stems lean diagonally inward, further out they point straight in.
            lean = (45.0 - 45.0 * k) * 0.6 + rng.uniform(-40.0, 40.0)
            if horizontal:
                x, y = pos, -2.0
                ang = (90.0 - lean) * DEG
            else:
                x, y = -2.0, pos
                ang = lean * DEG
            length = span * (1.0 - 0.5 * k) * rng.uniform(0.22, 0.55)
            g.add_stem(x, y, ang, length, width=rng.uniform(1.0, 1.35), bright=rng.uniform(0.7, 1.0),
                       start=int(rng.uniform(0, 25)))
            pos += rng.uniform(14.0, 30.0)
    seed_spots(g, rng, cv, 14, 0.35, span * 0.28, 10, 140)


def seed_edge(g, rng, cv, reach_px, count_scale, start_spread, spots):
    w = cv.w
    x = rng.uniform(0.05, 0.10) * w
    while x < w * 0.95:
        u = x / w
        weight = smoothstep(0.02, 0.22, u) * smoothstep(0.98, 0.78, u)
        if weight > 0.05:
            ang = (90.0 + rng.uniform(-72.0, 72.0)) * DEG
            g.add_stem(x, -2.0, ang, reach_px * rng.uniform(0.25, 0.6) * (0.5 + 0.5 * weight),
                       width=rng.uniform(1.0, 1.35), bright=rng.uniform(0.7, 1.0),
                       start=int(rng.uniform(0, start_spread)))
        x += rng.uniform(16.0, 34.0) / count_scale
    seed_spots(g, rng, cv, spots, 0.35, reach_px * 0.3, 10, 120)


def add_hoar(cv, edge_dist_fn, seed):
    """Granular hoar frost and a denser rime band at the border, cleared around crystals."""
    w, h = cv.w, cv.h
    near = box_blur(box_blur(cv.all_core(), w, h, 3), w, h, 3)
    haze = [0.0] * (w * h)
    for py in range(h):
        row = py * w
        for px in range(w):
            idx = row + px
            f = cv.field(px, py)
            if f <= 0.02:
                continue
            grain = hash2(px, py, seed)
            speck = smoothstep(0.45, 0.8, fbm(px / 2.2, py / 2.2, 2, seed + 3))
            g = 0.6 * grain * grain * grain + 0.4 * speck
            amount = smoothstep(0.04, 0.8, f) * (0.025 + 0.10 * g)
            e = edge_dist_fn(px, py)
            wob = fbm(px / 22.0, py / 22.0, 2, seed + 11)
            band = smoothstep(10.0 + 22.0 * wob, 0.0, e) * (0.22 + 0.26 * g)
            amount = max(amount, band * smoothstep(0.0, 0.25, f))
            haze[idx] = amount * (1.0 - 0.8 * clamp(near[idx] * 1.6))
    return haze


def box_blur(src, w, h, r):
    tmp = [0.0] * (w * h)
    out = [0.0] * (w * h)
    span = 2 * r + 1
    for y in range(h):
        row = y * w
        acc = 0.0
        for x in range(-r, r + 1):
            acc += src[row + min(w - 1, max(0, x))]
        for x in range(w):
            tmp[row + x] = acc / span
            acc += src[row + min(w - 1, x + r + 1)] - src[row + max(0, x - r)]
    for x in range(w):
        acc = 0.0
        for y in range(-r, r + 1):
            acc += tmp[min(h - 1, max(0, y)) * w + x]
        for y in range(h):
            out[y * w + x] = acc / span
            acc += tmp[min(h - 1, y + r + 1) * w + x] - tmp[max(0, y - r) * w + x]
    return out


def composite_lines(core, fringe):
    """Premultiplied RGBA of one crystal layer: refraction fringe under the bright core."""
    fr, fg, fb = COLOR_FRINGE
    cr, cg, cb = COLOR_CORE
    out = [None] * len(core)
    for i, c in enumerate(core):
        a_f = fringe[i] * 0.32 * (1.0 - c)
        a_c = c * 0.92
        out[i] = (
            cr * a_c + fr * a_f * (1.0 - a_c),
            cg * a_c + fg * a_f * (1.0 - a_c),
            cb * a_c + fb * a_f * (1.0 - a_c),
            a_c + a_f * (1.0 - a_c),
        )
    return out


def composite_veil(cv, haze):
    """Premultiplied RGBA of hoar frost plus the milky veil over the feathers."""
    # Fine crystals scatter light: a soft milky veil over the feathers, not dark gaps.
    veil = box_blur(box_blur(cv.all_core(), cv.w, cv.h, 2), cv.w, cv.h, 2)
    hr, hg, hb = COLOR_HAZE
    out = [None] * (cv.w * cv.h)
    for i, h in enumerate(haze):
        a = min(1.0, h + clamp(veil[i] * 1.3) * 0.30)
        out[i] = (hr * a, hg * a, hb * a, a)
    return out


def squeeze(pixels, w, h):
    """Area-resample a premultiplied canvas of width w down to TILE pixels."""
    if w == TILE:
        return pixels
    sx = w / TILE
    out = [None] * (TILE * h)
    for ox in range(TILE):
        x0 = ox * sx
        x1 = x0 + sx
        taps = []
        ix = int(x0)
        while ix < x1 and ix < w:
            wt = min(x1, ix + 1) - max(x0, ix)
            if wt > 0:
                taps.append((ix, wt / sx))
            ix += 1
        for y in range(h):
            row = y * w
            r = g = b = a = 0.0
            for ix, wt in taps:
                pr, pg, pb, pa = pixels[row + ix]
                r += pr * wt
                g += pg * wt
                b += pb * wt
                a += pa * wt
            out[y * TILE + ox] = (r, g, b, a)
    return out


def build_tile(aspect, field_fn, seed, seeder, edge_dist_fn):
    cv = Canvas(aspect, field_fn, seed)
    g = Grower(cv, seed)
    seeder(g, random.Random(seed * 7 + 1), cv)
    g.grow()
    haze = add_hoar(cv, edge_dist_fn, seed)
    return (
        squeeze(composite_lines(cv.core[0], cv.fringe[0]), cv.w, cv.h),
        squeeze(composite_lines(cv.core[1], cv.fringe[1]), cv.w, cv.h),
        squeeze(composite_veil(cv, haze), cv.w, cv.h),
    )


def build_tiles():
    corner_a = build_tile(
        ASPECT_CORNER, corner_field(0.98), 101,
        lambda g, rng, cv: seed_corner(g, rng, cv, 0.98),
        lambda x, y: min(x, y))
    corner_b = build_tile(
        ASPECT_CORNER, corner_field(0.92), 211,
        lambda g, rng, cv: seed_corner(g, rng, cv, 0.92),
        lambda x, y: min(x, y))
    edge = build_tile(
        ASPECT_EDGE, edge_field(0.62, 0.35), 401,
        lambda g, rng, cv: seed_edge(g, rng, cv, TILE * 0.6, 1.0, 30, 8),
        lambda x, y: y)
    tendril = build_tile(
        ASPECT_TENDRIL, edge_field(0.92, 0.75), 601,
        lambda g, rng, cv: seed_edge(g, rng, cv, TILE * 0.9, 0.85, 20, 7),
        lambda x, y: y)
    return ((0, 0, corner_a), (1, 0, corner_b), (0, 1, edge), (1, 1, tendril))


def to_bgra(pixel):
    r, g, b, a = pixel
    ai = int(round(clamp(a) * 255))
    if ai == 0:
        return b"\x00\x00\x00\x00"
    inv = 1.0 / a
    return bytes((
        int(round(clamp(b * inv) * 255)),
        int(round(clamp(g * inv) * 255)),
        int(round(clamp(r * inv) * 255)),
        ai,
    ))


def rle_row(row):
    """TGA RLE packets for one scanline of 4-byte pixels (packets never cross rows)."""
    out = bytearray()
    n = len(row)
    i = 0
    while i < n:
        j = i + 1
        while j < n and j - i < 128 and row[j] == row[i]:
            j += 1
        if j - i >= 2:
            out.append(0x80 | (j - i - 1))
            out += row[i]
            i = j
            continue
        j = i + 1
        while j < n and j - i < 128 and not (j + 1 < n and row[j] == row[j + 1]):
            j += 1
        out.append(j - i - 1)
        for k in range(i, j):
            out += row[k]
        i = j
    return out


def write_layers():
    tiles = build_tiles()
    for layer, path in enumerate(LAYER_TARGETS):
        image = [b"\x00\x00\x00\x00"] * (SIZE * SIZE)
        for tx, ty, layers in tiles:
            pixels = layers[layer]
            ox = tx * TILE
            oy = ty * TILE
            for py in range(TILE):
                dst = (oy + py) * SIZE + ox
                src = py * TILE
                for px in range(TILE):
                    image[dst + px] = to_bgra(pixels[src + px])
        # RLE true-colour TGA (type 10), 32 bpp, top-left origin, 8-bit alpha (descriptor 0x28).
        data = bytearray(pack("<BBBHHBHHHHBB", 0, 0, 10, 0, 0, 0, 0, 0, SIZE, SIZE, 32, 0x28))
        for y in range(SIZE):
            data += rle_row(image[y * SIZE:(y + 1) * SIZE])
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(bytes(data))
        print(f"Wrote {path} ({path.stat().st_size} bytes)")


def mask_value(px, py):
    half = MASK_SIZE / 2.0
    dx = (px + 0.5 - half) / half
    dy = (py + 0.5 - half) / half
    r = hypot(dx, dy)
    if r < 1e-6:
        return 1.0
    cx = dx / r
    cy = dy / r
    # Seamless around the circle: noise sampled on a ring.
    lobes = fbm(cx * 3.4 + 11.0, cy * 3.4 + 7.0, 3, 901)
    ripples = fbm(cx * 9.0 + 3.0, cy * 9.0 + 5.0, 2, 907)
    # Narrow spikes: crystal tips running ahead of the front
    spikes = smoothstep(0.55, 0.85, fbm(cx * 24.0 + 1.0, cy * 24.0 + 9.0, 2, 919))
    front = 0.68 + 0.18 * lobes + 0.08 * (ripples - 0.5) + 0.09 * spikes
    grain = fbm(px / 3.0, py / 3.0, 2, 911)
    v = smoothstep(front + 0.012, front - 0.05, r + (grain - 0.5) * 0.07)
    return v if r >= MASK_FULL_RADIUS else 1.0


def write_mask(path):
    data = bytearray(pack("<BBBHHBHHHHBB", 0, 0, 10, 0, 0, 0, 0, 0,
                          MASK_SIZE, MASK_SIZE, 32, 0x28))
    for py in range(MASK_SIZE):
        row = []
        for px in range(MASK_SIZE):
            vi = int(round(clamp(mask_value(px, py)) * 255))
            row.append(bytes((vi, vi, vi, vi)))
        data += rle_row(row)
    path.write_bytes(bytes(data))


if __name__ == "__main__":
    write_layers()
    write_mask(MASK_TARGET)
    print(f"Wrote {MASK_TARGET} ({MASK_TARGET.stat().st_size} bytes)")
