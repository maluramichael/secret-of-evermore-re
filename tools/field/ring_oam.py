"""Print the visible OAM entries of state dumps (state_<F>_oam.bin or an oracle checkpoint's oam.bin).

    uv run python tools/field/ring_oam.py <oam.bin> ...
"""
import sys
from pathlib import Path

for path in sys.argv[1:]:
    oam = Path(path).read_bytes()
    print("==", Path(path).name)
    for i in range(128):
        x, y, tile, attr = oam[i * 4:i * 4 + 4]
        high = oam[512 + i // 4] >> (2 * (i % 4)) & 3
        x |= (high & 1) << 8
        if y == 0xE0 and tile == 0xE0:
            continue
        if x >= 0x100:
            x -= 0x200
        print(f"{i:3} x={x:4} y={y:3} tile={tile | (attr & 1) << 8:03X} pal={attr >> 1 & 7} pri={attr >> 4 & 3} "
              f"flip={attr >> 6} {'16' if high & 2 else '8'}")
