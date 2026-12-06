"""Table of the windows, borders and texts a ring probe run opened (ring.txt).

    uv run python tools/field/ring_windows.py <run-dir>/ring.txt <from> <to>

Window fields as in docs/text.md: row/column in tiles, size, margin, top, line gap, flags, pattern, VRAM word.
"""
import sys

lo, hi = int(sys.argv[2]), int(sys.argv[3])
for line in open(sys.argv[1]):
    p = line.split()
    f = int(p[0])
    if not lo <= f <= hi:
        continue
    if p[1] == "win_open":
        raw = bytes.fromhex(p[4])

        def w(o):
            v = raw[o] | raw[o + 1] << 8
            return v - 0x10000 if v & 0x8000 and o in (8, 10, 12) else v

        print(f"{f} window ${p[2][2:]} row={w(0x14)} col={w(0x16)} size={w(0x1C)}x{w(0x1E)} margin={w(0x0A)} "
              f"top={w(0x0C)} gap={w(0x08)} attr={w(0x28):04X} pattern=${w(0x26):04X} open={w(0x2A):04X} vram=${w(0x1A):04X}")
    elif p[1] == "border":
        dp = bytes.fromhex(p[6][3:])
        col, row, wd, ht = (dp[i] | dp[i + 1] << 8 for i in (0, 2, 4, 6))
        print(f"{f} border col={col} row={row} size={wd}x{ht} ({p[2]})")
