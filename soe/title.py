"""Boot sequence of the Europe ROM: Squaresoft logo, title scene data, Mesen ground truth.

Everything here is described in docs/title.md. Frame numbers are Mesen2 ``ppu.frameCount`` at the
start of a frame (the first frame after power-on is 1); the Europe ROM runs at 50 Hz (PAL).

    uv run python -m soe.title logo <out_dir>          # logo graphics as PNG sheets + schedule.txt
    uv run python -m soe.title dump <out_dir> [last]   # Mesen ground truth (tools/mesen/title_dump.lua)
    uv run python -m soe.title verify <dump_dir>       # logo schedule against a dump (registers, CGRAM)

``dump`` needs MESEN (path to Mesen.exe). It runs Mesen through soe.mesen.run (one emulator per
machine) with the switches of the Slice-1 oracle (SWITCHES): ``--snes.port1.type=SnesController``,
because a portable Mesen2 2.1.1 configuration without a "Snes" section has no controller in port 1,
emu.setInput() then has no effect and the NMI takes another path ($4016 bit 0 selects $4218 or
$421A); and ``--snes.ramPowerOnState=AllZeros``, so power-on RAM is not random.
"""
from __future__ import annotations

import os
import subprocess
import sys
from dataclasses import dataclass, field
from pathlib import Path

from .mapbake import decompress_lzss

ROOT = Path(__file__).resolve().parents[1]
DUMP_LUA = ROOT / "tools" / "mesen" / "title_dump.lua"

# Checkpoints dumped in full by `dump` (VRAM, CGRAM, OAM, WRAM, registers, screenshot).
CHECKPOINTS = (30, 54, 64, 100, 150, 200, 250, 300, 308, 388, 389, 400, 508, 509, 516, 523, 600, 1000, 1300,
               1560, 1650, 1700, 1750, 1880, 1950, 2050, 2112, 2200, 2300)

# Frames that depend on CPU time rather than data (measured with Mesen2 2.1.1, cold boot, no input).
FIRST_NMI = 4          # first frame with the NMI copy of the shadow registers
LOGO_REGISTERS = 7     # $80B3B0 has written the logo PPU registers
LOGO_BLANK = 8         # INIDISP shadow $80 (forced blank for loading)
LOGO_CHR = 20          # $C7:0100 decompressed and in VRAM $8000
LOGO_MAP = 23          # $C7:13A0 in VRAM $0000
LOGO_PRESENTS = 29     # $C7:163B in VRAM $4000, BG3 tilemap filled
LOGO_ON = 30           # "PRESENTS" rows, palettes, scroll shadows ready, display on
LOGO_LOOP = LOGO_ON + 0x18  # $80B639: 24 frames wait, then one loop pass per frame


def file_offset(snes: int) -> int:
    return snes & 0x3FFFFF


def _u16(d: bytes, o: int) -> int:
    return d[o] | d[o + 1] << 8


def _s16(v: int) -> int:
    v &= 0xFFFF
    return v - 0x10000 if v & 0x8000 else v


@dataclass
class LogoData:
    chr: bytes             # $C7:0100 LZSS, 0x1800 bytes, 4bpp BG1/BG2 -> VRAM $8000
    tilemap: bytes         # $C7:13A0 LZSS, 0x800 bytes, BG1/BG2 tilemap -> VRAM $0000
    presents_chr: bytes    # $C7:163B LZSS, 0x1400 bytes, 2bpp BG3 -> VRAM $4000
    presents_map: bytes    # $C7:1B2D, 3 rows x 16 entries -> VRAM words $08A0, $08C0, $08E0
    palette: list[int]     # $C7:0000, 256 colors (bit 15 is dropped by CGRAM)
    palette_head: list[int]  # $C7:1633, colors 0-3
    wobble1: list[int] = field(default_factory=list)  # $80B531, 32 signed words
    wobble2: list[int] = field(default_factory=list)  # $80B551


def logo_data(rom: bytes) -> LogoData:
    chr_, _ = decompress_lzss(rom, file_offset(0xC70100))
    tilemap, _ = decompress_lzss(rom, file_offset(0xC713A0))
    presents, _ = decompress_lzss(rom, file_offset(0xC7163B))
    o = file_offset(0xC71B2D)
    return LogoData(
        chr=bytes(chr_), tilemap=bytes(tilemap), presents_chr=bytes(presents), presents_map=rom[o:o + 0x60],
        palette=[_u16(rom, file_offset(0xC70000) + 2 * i) for i in range(256)],
        palette_head=[_u16(rom, file_offset(0xC71633) + 2 * i) for i in range(4)],
        wobble1=[_s16(_u16(rom, file_offset(0x80B531) + 2 * i)) for i in range(32)],
        wobble2=[_s16(_u16(rom, file_offset(0x80B551) + 2 * i)) for i in range(32)])


@dataclass
class LogoFrame:
    frame: int
    bg1: tuple[int, int]   # HOFS/VOFS shadows ($010E/$0110) shown from this frame, 16 bit
    bg2: tuple[int, int]   # $0112/$0114
    colors23: tuple[int, int] | None  # CGRAM colors 2 and 3 written in the vblank before this frame


def logo_schedule(d: LogoData) -> list[LogoFrame]:
    """The loop $80B66B, one entry per pass. Same arithmetic as the 65816 code (16-bit wrap)."""
    x1, y1, x2, y2, idx, fade = 0x128, 0xFFBF, 0x120, 0xFFC7, 0, 0xFFF5
    out = []
    frame = LOGO_LOOP
    while True:
        x1 = (x1 - 1) & 0xFFFF
        y1 = (y1 + 2) & 0xFFFF
        x2 = (x2 - 1) & 0xFFFF
        y2 = (y2 + 2) & 0xFFFF
        bg1 = ((x1 + d.wobble1[idx >> 1]) & 0xFFFF, y1)
        bg2 = ((x2 + d.wobble2[idx >> 1]) & 0xFFFF, y2)
        idx = (idx + 4) & 0x3F
        a = _s16(fade)
        v = None
        fade = (fade + 1) & 0xFFFF
        if a < 0x51:
            if _s16(fade) >= 0:
                v = fade >> 2                  # fade in
        elif a < 0xF1:
            v = ((0xF0 - a) >> 1) >> 2         # fade out
        out.append(LogoFrame(frame, bg1, bg2, None if v is None else (v & 0xFF, (v & 0xFF) >> 1)))
        if _s16(y1 - 0x1BD) >= 0:
            return out
        frame += 1


def _png_4bpp(data: bytes, path: Path, bpp: int = 4) -> None:
    from PIL import Image
    tb = 8 * bpp
    n = len(data) // tb
    cols = 16
    img = Image.new("L", (cols * 8, (n + cols - 1) // cols * 8))
    px = img.load()
    for t in range(n):
        for y in range(8):
            planes = [data[t * tb + 2 * y + (p // 2) * 16 + (p % 2)] for p in range(bpp)]
            for x in range(8):
                c = sum(((planes[p] >> (7 - x)) & 1) << p for p in range(bpp))
                px[(t % cols) * 8 + x, (t // cols) * 8 + y] = c * (255 // ((1 << bpp) - 1))
    img.save(path)


# Same switches as the Slice-1 oracle (re-evermore docs/slice.md): RAM, VRAM, ARAM and SRAM start as zeros, and a
# controller sits in port 1. Both change CPU time on the way to the title (frames from 389 on).
SWITCHES = ["--doNotSaveSettings", "--snes.ramPowerOnState=AllZeros", "--snes.port1.type=SnesController"]


def run_mesen(lua: Path, env: dict, timeout: int = 900, controller: bool = True):
    """soe.mesen.run with SWITCHES (see module docstring); controller=False runs Mesen's plain setup."""
    from . import mesen
    if not controller:
        return mesen.run(lua, env=env, timeout=timeout)
    orig = subprocess.run

    def with_switches(cmd, **kw):
        return orig(cmd[:3] + SWITCHES + cmd[3:], **kw)

    mesen.subprocess.run = with_switches
    try:
        return mesen.run(lua, env=env, timeout=timeout)
    finally:
        mesen.subprocess.run = orig


def dump(out: Path, last: int = 2300, frames=CHECKPOINTS, inputs: str = "") -> int:
    out.mkdir(parents=True, exist_ok=True)
    env = {"SOE_OUT": str(out).replace("\\", "/").rstrip("/") + "/", "SOE_LAST": str(last),
           "SOE_DUMP": ",".join(map(str, frames)), "SOE_INPUT": inputs}
    p = run_mesen(DUMP_LUA, env, controller=True)
    return p.returncode


def verify(dump_dir: Path, rom: bytes) -> bool:
    """Check the logo schedule against regs.txt and cgram.bin of a title_dump.lua run."""
    d = logo_data(rom)
    regs = {}
    for line in (dump_dir / "regs.txt").read_text().splitlines():
        p = line.split()
        regs[int(p[0])] = [int(x, 16) for x in p[1:]]
    cg = (dump_dir / "cgram.bin").read_bytes()
    first = min(regs)
    ok = True
    for e in logo_schedule(d):
        r = regs[e.frame]
        have = (r[10], r[14], r[11], r[15])   # hofs0, vofs0, hofs1, vofs1 (10 bit)
        want = (e.bg1[0] & 0x3FF, e.bg1[1] & 0x3FF, e.bg2[0] & 0x3FF, e.bg2[1] & 0x3FF)
        if have != want:
            print(f"frame {e.frame}: scroll {have} != {want}")
            ok = False
        if e.colors23:
            o = (e.frame - first) * 512
            c2, c3 = _u16(cg, o + 4), _u16(cg, o + 6)
            if (c2, c3) != e.colors23:
                print(f"frame {e.frame}: colors 2/3 {c2:04X} {c3:04X} != {e.colors23}")
                ok = False
    print("logo schedule", "matches" if ok else "differs", f"({len(logo_schedule(d))} passes)")
    return ok


def main(argv: list[str]) -> int:
    from .rom import Rom
    rom = Rom(os.environ.get("SOE_ROM") or ROOT / "Secret of Evermore (Europe).sfc").data
    if len(argv) >= 2 and argv[0] == "logo":
        out = Path(argv[1])
        out.mkdir(parents=True, exist_ok=True)
        d = logo_data(rom)
        _png_4bpp(d.chr, out / "logo_chr_4bpp.png", 4)
        _png_4bpp(d.presents_chr, out / "presents_chr_2bpp.png", 2)
        with open(out / "schedule.txt", "w") as f:
            for e in logo_schedule(d):
                f.write(f"{e.frame} bg1={e.bg1[0]:04X},{e.bg1[1]:04X} bg2={e.bg2[0]:04X},{e.bg2[1]:04X} "
                        f"c23={e.colors23}\n")
        return 0
    if len(argv) >= 2 and argv[0] == "dump":
        return dump(Path(argv[1]), int(argv[2]) if len(argv) > 2 else 2300, inputs=os.environ.get("SOE_INPUT", ""))
    if len(argv) >= 2 and argv[0] == "verify":
        return 0 if verify(Path(argv[1]), rom) else 1
    print(__doc__)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
