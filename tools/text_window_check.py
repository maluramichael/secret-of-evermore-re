"""Compare soe.fonts.TextWindow with a Mesen dump from tools/mesen/text_probe.lua.

    uv run python tools/text_window_check.py <dump prefix, e.g. .../d03> <window addr hex> <text>
        [--font N] [--stops N]

<window addr> is the window struct in WRAM ($7E:034D, $7E:0435, ...); the probe logs it ("win ...").
<text> is either a text id ("id:533"), a file offset of a plain string ("off:52065") or a
WRAM address of the expanded bytes ("wram:7FD81E"). The window's size, margins, flags and VRAM
tile base are read from the struct in the same dump (fields as listed in soe.fonts.TextWindow),
several texts separated by commas are drawn one after the other (the cursor stays where the
previous one ended, as in the credits), "@1" after a text selects font 1 for it. The result is compared byte by byte with the window's tiles in the dumped VRAM.
"""
from __future__ import annotations

import argparse
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT))

from soe.dialogue import EuropeText  # noqa: E402
from soe.fonts import TextWindow, read_font  # noqa: E402

ROM = ROOT / "Secret of Evermore (Europe).sfc"


def window_from_wram(wram: bytes, addr: int, rom: bytes) -> tuple[TextWindow, int]:
    def w(o):
        return wram[addr + o] | wram[addr + o + 1] << 8
    pat = w(0x26)
    win = TextWindow(width=w(0x1C), height=w(0x1E), margin=w(0x0A), top=w(0x0C), space=w(0x04),
                     spacing=w(0x06), line_gap=w(0x08), flags=w(0x12) & ~0x80,
                     pattern=rom[0x040000 + pat:0x040000 + pat + 16])
    return win, w(0x1A) * 2


def text_bytes(spec: str, rom: bytes, wram: bytes) -> bytes:
    kind, _, v = spec.partition(":")
    if kind == "id":
        return EuropeText(rom).raw(int(v))
    if kind == "off":
        o = int(v, 16)
        return rom[o:rom.index(0, o) + 1]
    if kind == "wram":
        a = int(v, 16) - 0x7E0000
        return wram[a:wram.index(0, a) + 1]
    raise ValueError(spec)


def main(argv=None) -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("dump")
    ap.add_argument("window")
    ap.add_argument("text")
    ap.add_argument("--font", type=int, default=0)
    ap.add_argument("--stops", type=int, default=0, help="stop the last text at this stop (0: run to the end)")
    ap.add_argument("--keep-align", action="store_true", help="keep center/right flags from the dumped window")
    ap.add_argument("--x", type=int, default=None, help="start x if the caller does not start at the margin")
    a = ap.parse_args(argv)
    rom = ROM.read_bytes()
    vram = Path(a.dump + "_vram.bin").read_bytes()
    wram = Path(a.dump + "_wram.bin").read_bytes()
    win, vaddr = window_from_wram(wram, int(a.window, 16), rom)
    if a.x is not None:
        win.x = a.x
    fonts = [read_font(rom, 0), read_font(rom, 1)]
    if not a.keep_align:
        win.flags &= ~0x30
    specs = a.text.split(",")
    for n, spec in enumerate(specs):   # several texts drawn one after the other into the same window
        spec, _, f = spec.partition("@")
        last = n == len(specs) - 1
        stop = win.draw_text(fonts[int(f) if f else a.font], text_bytes(spec, rom, wram),
                             stops=a.stops if last and a.stops else 1 << 30)
    got = win.tiles()
    want = vram[vaddr:vaddr + len(got)]
    diff = [i for i in range(len(got)) if got[i] != want[i]]
    print(f"window {a.window}: {win.width}x{win.height} tiles at VRAM 0x{vaddr:04X}, stop {stop}, "
          f"{len(got) - len(diff)}/{len(got)} bytes equal")
    for i in diff[:12]:
        t = i // 16
        print(f"  byte 0x{i:04X} (tile {t}, col {t // win.height}, row {(i % (win.height * 16)) // 2}): "
              f"got {got[i]:02X} want {want[i]:02X}")
    return 0 if not diff else 1


if __name__ == "__main__":
    sys.exit(main())
