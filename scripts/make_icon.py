#!/usr/bin/env python3
"""Generate App/Assets.xcassets/AppIcon.appiconset/AppIcon.png (1024x1024).

Concept: near-black vertical gradient (#1C1C1E -> #000000), a soft red-pink
(#FA2D48) glow low on the canvas, and a bold white waveform of five rounded
bars with a red eighth note above it. No text.

Full-bleed and opaque: iOS applies the rounded mask itself, and the asset
catalog rejects a transparent or pre-rounded source.

Pillow renders the icon when it is installed; otherwise the same composition is
drawn with the standard library only (zlib + struct), so a build machine never
needs pip. Force a path with MUSICTAPE_ICON=pillow or MUSICTAPE_ICON=stdlib.
"""

from __future__ import annotations

import math
import os
import struct
import zlib
from pathlib import Path

SIZE = 1024
TOP = (28, 28, 30)        # #1C1C1E
BOTTOM = (0, 0, 0)        # #000000
GLOW = (250, 45, 72)      # #FA2D48
WHITE = (255, 255, 255)

OUT = Path(__file__).resolve().parent.parent / "App/Assets.xcassets/AppIcon.appiconset/AppIcon.png"

# Five rounded bars, widest at the centre, sitting on a shared baseline.
BAR_W = 62
BAR_GAP = 34
BAR_R = BAR_W // 2
BASELINE = 790
HEIGHTS = (152, 258, 360, 258, 152)
BARS_X0 = (SIZE - (len(HEIGHTS) * BAR_W + (len(HEIGHTS) - 1) * BAR_GAP)) // 2

# Eighth note above the waveform: head, stem, flag.
NOTE_HEAD = (470, 336, 54)              # cx, cy, r
NOTE_STEM = (504, 190, 24, 146)         # x, y, w, h
NOTE_FLAG = ((504, 190), (602, 228), (602, 292), (504, 258))

# Radial glow low on the canvas (elliptical, so it spreads wider than tall).
GLOW_CENTER = (512.0, 770.0)
GLOW_RADII = (600.0, 380.0)
GLOW_STRENGTH = 0.62


def _bar_rects() -> list[tuple[int, int, int, int]]:
    rects = []
    for i, height in enumerate(HEIGHTS):
        x = BARS_X0 + i * (BAR_W + BAR_GAP)
        rects.append((x, BASELINE - height, x + BAR_W, BASELINE))
    return rects


def _gradient_color(t: float) -> tuple[int, int, int]:
    """t = 0 at the top, 1 at the bottom; eased so the top stays dark longer."""
    k = t ** 0.9
    return tuple(round(TOP[i] + (BOTTOM[i] - TOP[i]) * k) for i in range(3))


# --------------------------------------------------------------------------- pillow


def render_with_pillow(out: Path) -> None:
    from PIL import Image, ImageChops, ImageDraw, ImageFilter

    img = Image.new("RGB", (SIZE, SIZE), BOTTOM)
    draw = ImageDraw.Draw(img)
    for y in range(SIZE):
        draw.line([(0, y), (SIZE, y)], fill=_gradient_color(y / (SIZE - 1)))

    # Soft glow: one ellipse, blurred hard, then blended over the gradient.
    glow = Image.new("L", (SIZE, SIZE), 0)
    ImageDraw.Draw(glow).ellipse(
        (
            GLOW_CENTER[0] - GLOW_RADII[0],
            GLOW_CENTER[1] - GLOW_RADII[1],
            GLOW_CENTER[0] + GLOW_RADII[0],
            GLOW_CENTER[1] + GLOW_RADII[1],
        ),
        fill=255,
    )
    glow = glow.filter(ImageFilter.GaussianBlur(150))
    # Gamma on the blurred mask steepens the falloff, so the halo stays in the
    # lower third instead of washing the whole canvas red.
    glow = glow.point(lambda v: int((v / 255) ** 2.3 * GLOW_STRENGTH * 255))
    img = Image.composite(Image.new("RGB", (SIZE, SIZE), GLOW), img, glow)

    bars = Image.new("L", (SIZE, SIZE), 0)
    bar_draw = ImageDraw.Draw(bars)
    for x0, y0, x1, y1 in _bar_rects():
        bar_draw.rounded_rectangle((x0, y0, x1, y1), radius=BAR_R, fill=255)

    note = Image.new("L", (SIZE, SIZE), 0)
    note_draw = ImageDraw.Draw(note)
    cx, cy, r = NOTE_HEAD
    note_draw.ellipse((cx - r, cy - r, cx + r, cy + r), fill=255)
    sx, sy, sw, sh = NOTE_STEM
    note_draw.rounded_rectangle((sx, sy, sx + sw, sy + sh), radius=sw // 2, fill=255)
    note_draw.polygon(list(NOTE_FLAG), fill=255)

    # One shared drop shadow keeps the glyph off the glow.
    glyph = ImageChops.lighter(bars, note)
    shadow = glyph.filter(ImageFilter.GaussianBlur(26)).point(lambda v: int(v * 0.55))
    img.paste(Image.new("RGB", (SIZE, SIZE), BOTTOM), (0, 16), shadow)

    img.paste(Image.new("RGB", (SIZE, SIZE), WHITE), (0, 0), bars)
    img.paste(Image.new("RGB", (SIZE, SIZE), GLOW), (0, 0), note)

    out.parent.mkdir(parents=True, exist_ok=True)
    img.save(out, format="PNG", optimize=True)
    print(f"wrote {out} ({out.stat().st_size} bytes, {img.mode} {img.size[0]}x{img.size[1]}, pillow)")


# --------------------------------------------------------------------------- stdlib


def _rrect_sdf(x: float, y: float, x0: int, y0: int, x1: int, y1: int, r: int) -> float:
    """Signed distance to a rounded rectangle; negative inside."""
    dx = max(x0 + r - x, 0.0, x - (x1 - r))
    dy = max(y0 + r - y, 0.0, y - (y1 - r))
    return math.hypot(dx, dy) - r


def _inside_polygon(x: float, y: float, points: tuple[tuple[int, int], ...]) -> bool:
    inside = False
    j = len(points) - 1
    for i, (xi, yi) in enumerate(points):
        xj, yj = points[j]
        if (yi > y) != (yj > y) and x < (xj - xi) * (y - yi) / (yj - yi) + xi:
            inside = not inside
        j = i
    return inside


def _write_png(path: Path, rows: list[bytes], width: int, height: int) -> None:
    def chunk(tag: bytes, data: bytes) -> bytes:
        return (
            struct.pack(">I", len(data))
            + tag
            + data
            + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)
        )

    ihdr = struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0)
    png = (
        b"\x89PNG\r\n\x1a\n"
        + chunk(b"IHDR", ihdr)
        + chunk(b"IDAT", zlib.compress(b"".join(rows), 9))
        + chunk(b"IEND", b"")
    )
    path.write_bytes(png)


def render_with_stdlib(out: Path) -> None:
    bars = _bar_rects()
    hx, hy, hr = NOTE_HEAD
    sx, sy, sw, sh = NOTE_STEM
    stem_rect = (sx, sy, sx + sw, sy + sh)
    flag_box = (
        min(p[0] for p in NOTE_FLAG),
        min(p[1] for p in NOTE_FLAG),
        max(p[0] for p in NOTE_FLAG),
        max(p[1] for p in NOTE_FLAG),
    )

    rows: list[bytes] = []
    for y in range(SIZE):
        base = _gradient_color(y / (SIZE - 1))
        dy = (y - GLOW_CENTER[1]) / GLOW_RADII[1]
        active_bars = [b for b in bars if b[1] - 1 <= y <= b[3] + 1]
        row = bytearray()

        for x in range(SIZE):
            # gradient + radial glow, composited per pixel
            dx = (x - GLOW_CENTER[0]) / GLOW_RADII[0]
            g = max(0.0, 1.0 - math.hypot(dx, dy)) ** 1.6 * GLOW_STRENGTH
            r = base[0] + (GLOW[0] - base[0]) * g
            gg = base[1] + (GLOW[1] - base[1]) * g
            b = base[2] + (GLOW[2] - base[2]) * g

            # white bars
            for x0, y0, x1, y1 in active_bars:
                if x0 - 1 <= x <= x1 + 1:
                    a = min(1.0, max(0.0, 0.5 - _rrect_sdf(x, y, x0, y0, x1, y1, BAR_R)))
                    if a > 0.0:
                        r += (WHITE[0] - r) * a
                        gg += (WHITE[1] - gg) * a
                        b += (WHITE[2] - b) * a

            # red note: head, stem, flag
            a = 0.0
            if hx - hr - 1 <= x <= hx + hr + 1 and hy - hr - 1 <= y <= hy + hr + 1:
                a = min(1.0, max(0.0, 0.5 - (math.hypot(x - hx, y - hy) - hr)))
            if stem_rect[0] - 1 <= x <= stem_rect[2] + 1 and stem_rect[1] - 1 <= y <= stem_rect[3] + 1:
                a = max(a, min(1.0, max(0.0, 0.5 - _rrect_sdf(x, y, *stem_rect, sw // 2))))
            if flag_box[0] <= x <= flag_box[2] and flag_box[1] <= y <= flag_box[3]:
                if _inside_polygon(x + 0.5, y + 0.5, NOTE_FLAG):
                    a = 1.0
            if a > 0.0:
                r += (GLOW[0] - r) * a
                gg += (GLOW[1] - gg) * a
                b += (GLOW[2] - b) * a

            row += bytes((min(255, max(0, round(r))), min(255, max(0, round(gg))), min(255, max(0, round(b)))))

        rows.append(b"\x00" + bytes(row))

    out.parent.mkdir(parents=True, exist_ok=True)
    _write_png(out, rows, SIZE, SIZE)
    print(f"wrote {out} ({out.stat().st_size} bytes, RGB {SIZE}x{SIZE}, stdlib)")


# --------------------------------------------------------------------------- main


def main() -> None:
    forced = os.environ.get("MUSICTAPE_ICON", "").strip().lower()
    if forced != "stdlib":
        try:
            render_with_pillow(OUT)
            return
        except ImportError:
            if forced == "pillow":
                raise
            print("Pillow not installed, falling back to the stdlib renderer")
    render_with_stdlib(OUT)


if __name__ == "__main__":
    main()
