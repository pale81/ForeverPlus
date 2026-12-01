"""Draw the 16 wingbeat poses for Kranichflug. Requires Pillow."""
from math import cos, pi, sin
from pathlib import Path
from struct import pack

from PIL import Image, ImageDraw

TILE, GRID, AA = 128, 4, 4
TARGET = Path(__file__).resolve().parents[1] / "Media" / "GuidingWindCrane.tga"


def curve(start, *segments):
    """Sample a chain of cubic pen strokes in tile coordinates."""
    points = [start]
    for c1, c2, end in segments:
        a = points[-1]
        for step in range(1, 11):
            t = step / 10
            u = 1 - t
            points.append(tuple(u**3*a[i] + 3*u*u*t*c1[i] + 3*u*t*t*c2[i] + t**3*end[i] for i in (0, 1)))
    return points


def crane(phase):
    image = Image.new("RGBA", (TILE * AA, TILE * AA))
    pen = ImageDraw.Draw(image)

    def paint(points, color):
        pen.polygon([(round((64 + x) * AA), round((64 - y) * AA)) for x, y in points], fill=color)

    # Wing coordinates are measured from the shoulder. The wrist leads the primaries on each
    # downstroke. Both the span and the sweep change, even when the current is seen from above.
    for side in (-1, 1):
        def wing(points, color):
            shape = []
            for x, y in points:
                u = x / 56
                span = 0.85 + 0.15 * cos(phase - 0.65 * u)
                sweep = (11 * sin(phase - 0.65 * u) - 3) * u**1.35
                shape.append((side * (2 + x * span), y + sweep))
            paint(shape, color)

        # Long charcoal primaries fan out from under a pearl-white coverlet.
        for i in range(6):
            tip = (38 + 3.25 * i, -22 + 4.8 * i)
            shaft = (19 + 2 * i, 4 + 1.6 * i)
            feather = curve(shaft, ((29, 8), (tip[0] - 2, tip[1] + 8), tip),
                            ((tip[0] - 8, tip[1] + 1), (23, -4 + i), shaft))
            wing(feather, ["#293b49", "#344959", "#3e5562", "#496171", "#536a79", "#566d78"][i])
            wing(curve(shaft, ((31, 4+i), (tip[0]-3, tip[1]+4), tip),
                       ((tip[0]-6, tip[1]+3), (26, i), shaft)), "#dfb274")

        mantle = curve((0, 7), ((10, 11), (23, 15), (32, 13)),
                       ((39, 13), (48, 9), (55, 4)),
                       ((45, 6), (41, 5), (34, 2)),
                       ((27, -7), (14, -11), (3, -9)),
                       ((1, -6), (0, 0), (0, 7)))
        wing(mantle, "#9bafa9")
        for j in range(8):
            x = 3 + 3.5 * j
            tip = (x + 9 + 0.6*j, -12 + 1.7*j)
            wing(curve((x, 8), ((x+4, 10), (tip[0]-1, tip[1]+7), tip),
                       ((x+2, tip[1]+1), (x-2, 2), (x, 8))), "#d7e3da")
        wing(curve((0, 6), ((15, 13), (29, 19), (52, 6)),
                   ((35, 13), (24, 8), (15, 4)), ((8, 1), (3, 2), (0, 6))), "#fff5da")
        wing(curve((4, 7), ((18, 13), (30, 17), (44, 10)),
                   ((30, 15), (16, 10), (4, 7))), "#ffcc79")

    # Paired trailing legs, layered tail, slender neck, crimson crown and ochre bill.
    for side in (-1, 1):
        paint([(side, -13), (side*2.9, -13), (side*3.1, -28), (side*4.6, -35)], "#745948")
        paint([(side, -12), (side*2, -12), (side*4.1, -33)], "#e2b676")
    paint(curve((-4, -2), ((-9, -10), (-6, -17), (-4, -23)),
                ((-1, -17), (0, -20), (1, -24)), ((6, -17), (7, -7), (4, -1))), "#465767")
    paint(curve((0, 17), ((-9, 9), (-8, -4), (0, -19)),
                ((7, -10), (8, 4), (3, 13)), ((2, 16), (1, 16), (0, 17))), "#ebe7cf")
    paint(curve((1, -15), ((6, -6), (5, 6), (2, 14)),
                ((3, 4), (3, -6), (1, -15))), "#a3b6b5")
    paint(curve((-3, 7), ((-5, 16), (0, 27), (-2, 33)),
                ((-4, 37), (-1, 41), (2, 38)), ((6, 32), (0, 23), (3, 13))), "#425963")
    paint(curve((-3, 8), ((-4, 17), (1.8, 28), (-1, 34)),
                ((-2, 37), (1, 38), (2, 35)), ((4, 30), (-0.6, 21), (2, 12))), "#fff9df")
    paint([(-1.7, 36), (0, 47), (2, 37)], "#e7bd77")
    paint(curve((-2, 34), ((-3, 39), (1, 41), (2.4, 37)),
                ((2.4, 35), (0, 34), (-2, 34))), "#c65036")
    return image.resize((TILE, TILE), Image.Resampling.LANCZOS)


def main():
    width = GRID * TILE
    atlas = Image.new("RGBA", (width, width))
    for i in range(GRID * GRID):
        atlas.paste(crane(2*pi*i/(GRID*GRID)), ((i % GRID)*TILE, (i // GRID)*TILE))
    # Uncompressed BGRA, top-left origin, as in the other Guiding Wind textures.
    header = pack("<BBBHHBHHHHBB", 0, 0, 2, 0, 0, 0, 0, 0, width, width, 32, 0x28)
    TARGET.write_bytes(header + atlas.tobytes("raw", "BGRA"))


if __name__ == "__main__":
    main()
