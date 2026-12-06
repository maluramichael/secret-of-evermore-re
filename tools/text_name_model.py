"""Model of the name entry screen setup (Python prototype for re-evermore engine/scene/name_entry).

    uv run python tools/text_name_model.py <dump dir of tools/text_name_dump.py>

Builds VRAM and CGRAM as the game leaves them after the name entry setup ($808C02 -> $808CAD, $8D8000)
from the state at the start of frame 2173 (f02173_*.bin) and compares with the dump at frame 2190.
"""
from __future__ import annotations

import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT))

from soe.fonts import TextWindow, name_chars, read_font  # noqa: E402

ROM = (ROOT / "Secret of Evermore (Europe).sfc").read_bytes()
C4 = 0x040000


def rom(snes: int, n: int) -> bytes:
    o = snes & 0x3FFFFF
    return ROM[o:o + n]


def put(buf: bytearray, byte: int, data: bytes):
    buf[byte:byte + len(data)] = data


def border(mirror: list[int], col: int, row: int, cols: int, rows: int):
    for c in range(cols):
        mirror[row * 32 + col + c] = 0x0BF0 + (0 if c == 0 else 2 if c == cols - 1 else 1)
        mirror[(row + rows - 1) * 32 + col + c] = 0x0BF0 + (5 if c == 0 else 7 if c == cols - 1 else 6)
    for r in range(1, rows - 1):
        mirror[(row + r) * 32 + col] = 0x0BF3
        mirror[(row + r) * 32 + col + cols - 1] = 0x0BF4


def setup(vram: bytearray, cgram: bytearray, name: bytes = b"") -> None:
    font = read_font(ROM, 0)
    # $8CAED7: window system
    put(vram, 0x1FF8 * 2, bytes(16))              # fixed DMA of $8C:AFD9 (0000) to tile $3FF
    put(vram, 0x1FF0 * 2, b"\xff" * 16)           # fixed DMA of $8C:AFDB (FFFF) to tile $3FE
    put(cgram, 0, rom(0xC424E4, 8))
    put(cgram, 4 * 2, rom(0xC424C4, 8))           # $8CAFDD, window prefs $0B17 = 0: $8C:B03B[0]
    put(vram, 0x0B80 * 2, rom(0xC41FF4, 0xA0))    # $8C:B025[0]
    put(vram, 0x1F40 * 2, rom(0xC42054, 0x10))
    # $8CBB0A: menu screen
    put(cgram, 0x20 * 2, rom(0xC435B4, 0x80))
    put(cgram, 0, rom(0xC424E4, 8))
    put(cgram, 8 * 2, rom(0xC4252C, 8))
    put(vram, 0x1F80 * 2, rom(0xC42534, 0x80))
    put(vram, 0x2000 * 2, rom(0xC425B4, 0x1000))
    put(vram, 0x0000 * 2, rom(0xC43634, 0x700))
    # $8D8000: borders and windows
    mirror = [0x0FFF] * 1024
    border(mirror, 1, 4, 15, 4)
    border(mirror, 1, 8, 30, 10)
    border(mirror, 1, 18, 30, 8)
    wins = []
    defs = [  # map row, col, width, height, vram word, top
        (1, 2, 20, 3, 0x0C00, 7), (5, 2, 13, 2, 0x0E80, 2), (9, 2, 28, 8, 0x1100, 4), (19, 2, 28, 6, 0x1880, 4)]
    for row, col, w, h, vw, top in defs:
        win = TextWindow(width=w, height=h, margin=0, top=top, space=4, spacing=1, line_gap=1,
                         pattern=rom(0xC41F64, 16))
        first = (vw >> 3) | 0x2000
        for c in range(w):
            for r in range(h):
                mirror[(row + r) * 32 + col + c] = first + c * h + r
        wins.append((win, vw))
    wins[0][0].draw_text(font, rom(0xC52065, 0x20).split(b"\0")[0] + b"\0", stops=1 << 30)
    wins[2][0].draw_grid(font, name_chars(ROM), 18)
    if name:
        wins[1][0].draw_text(font, name + b"\0", stops=1 << 30)
    wins[3][0].draw_text(font, rom(0xC5207A, 0x80).split(b"\0")[0] + b"\0", stops=1 << 30)
    for i in range(0x380):                        # $8CB397 uploads 0x700 bytes = map rows 0-27
        vram[0x1000 + 2 * i] = mirror[i] & 0xFF
        vram[0x1000 + 2 * i + 1] = mirror[i] >> 8
    for win, vw in wins:
        put(vram, vw * 2, win.tiles())


def main(argv):
    d = Path(argv[1])
    vram = bytearray((d / "f02173_vram.bin").read_bytes())
    cgram = bytearray((d / "f02173_cgram.bin").read_bytes())
    setup(vram, cgram)
    want_v = (d / "f02190_vram.bin").read_bytes()
    want_c = (d / "f02190_cgram.bin").read_bytes()
    dv = [i for i in range(len(vram)) if vram[i] != want_v[i]]
    dc = [i for i in range(len(cgram)) if cgram[i] != want_c[i]]
    print(f"VRAM {len(vram) - len(dv)}/{len(vram)} equal, CGRAM {len(cgram) - len(dc)}/{len(cgram)} equal")
    for i in dv[:10]:
        print(f"  vram 0x{i:04X}: got {vram[i]:02X} want {want_v[i]:02X}")
    for i in dc[:10]:
        print(f"  cgram 0x{i:03X}: got {cgram[i]:02X} want {want_c[i]:02X}")
    return 0 if not dv and not dc else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv))
