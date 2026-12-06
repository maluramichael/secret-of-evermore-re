"""Reference model of the ring layout (docs/ring-menu.md), checked against a ring probe run.

    uv run python tools/field/ring_model.py <rom.sfc> <run-dir> <CMB_DUMP> [frame-shift]

Every icon draw ($8EB4E3 in ring.txt) and every cursor draw ($8EB555) is recomputed from the ROM sine table
$8088A3 and the WRAM of that frame (radius $0619, angle $061B, centre $0615/$0617, camera $59/$5B, offset
$0BFD/$0BFF, ring list DP $95). frame-shift is added to the frame numbers of ring.txt (run1 was logged one high).
"""
import re
import struct
import sys
from pathlib import Path

rom = Path(sys.argv[1]).read_bytes()
run = Path(sys.argv[2])
ranges = [tuple(int(x, 16) for x in r.split("-")) for r in sys.argv[3].split(",")]
shift = int(sys.argv[4]) if len(sys.argv) > 4 else 0
SINE = [struct.unpack_from("<h", rom, 0x0088A3 + 2 * i)[0] for i in range(256)]


def icon(i, n, cx, cy, radius, angle):
    """Position of entry i of n before the camera is subtracted ($8EB33D)."""
    theta = (angle - (i * 256) // n) & 0xFF
    s, c = SINE[theta], SINE[(theta + 64) & 0xFF]
    dx = (radius * ((abs(s) >> 1) & 0xFF)) >> 7
    dy = (3 * ((radius * ((abs(c) >> 1) & 0xFF)) >> 8)) >> 1
    return cx - dx if s >= 0 else cx + dx, cy - dy if c >= 0 else cy + dy


def cursor(cx, cy, radius):
    """Position of the selection bracket ($8EB520)."""
    return cx, cy - ((3 * radius) >> 2)


size = 4 + sum(hi - lo + 1 for lo, hi in ranges)
data = (run / "frames.bin").read_bytes()
frames = {struct.unpack_from("<I", data, o)[0]: data[o + 4:o + size] for o in range(0, len(data), size)}


def word(f, addr):
    off = 0
    for lo, hi in ranges:
        if lo <= addr <= hi:
            return struct.unpack_from("<H", frames[f], off + addr - lo)[0]
        off += hi - lo + 1
    raise KeyError(hex(addr))


def s16(v):
    return v - 0x10000 if v & 0x8000 else v


ok = bad = cok = cbad = 0
for line in (run / "ring.txt").read_text().splitlines():
    p = line.split()
    f = int(p[0]) + shift
    if p[1] == "draw" and p[2] == "from=8EB4E3":
        blk = int(p[3][4:], 16)
        x, y = int(p[4][2:]), int(p[5][2:])
        i = (blk - 0x06A3) // 16
        ring = word(f, 0x95)
        n = word(f, ring)
        px, py = icon(i, n, word(f, 0x615), word(f, 0x617), word(f, 0x619), word(f, 0x61B) & 0xFF)
        ex = (px - word(f, 0x59) + word(f, 0xBFD)) & 0xFFFF
        ey = (py - word(f, 0x5B) + word(f, 0xBFF)) & 0xFFFF
        if (ex, ey) == (x, y):
            ok += 1
        else:
            bad += 1
            if bad <= 5:
                print("icon", f, i, n, "log", s16(x), s16(y), "model", s16(ex), s16(ey))
    if p[1] == "meta" and p[2] == "from=8EB555":
        x, y = int(p[3][2:]), int(p[4][2:])
        px, py = cursor(word(f, 0x615), word(f, 0x617), word(f, 0x619))
        if ((px - word(f, 0x59)) & 0xFFFF, (py - word(f, 0x5B)) & 0xFFFF) == (x, y):
            cok += 1
        else:
            cbad += 1
            if cbad <= 5:
                print("cursor", f, "log", s16(x), s16(y), "model", px - word(f, 0x59), py - word(f, 0x5B))
print(f"icons: {ok} equal, {bad} different; cursor: {cok} equal, {cbad} different")
