"""Compare every room decoded purely from the ROM (soe.room) with the game's own map load in Mesen2.

For each map the emulator dump (soe.snescall, made on demand, needs MESEN) is compared with soe.room:
    grid      w*h words at $7F0000                    must be byte-exact, except cells that the map's entry
              scripts point at another stamp of the same room ("patched", e.g. door or collision state)
    stamps    8-byte records after the grid (BG1, BG2, collision words)   must be byte-exact
    chr       BG characters from VRAM $4000, per 8x8 tile, only tiles the ROM side fills
    cgram     BG palette rows 1-7
CHR and CGRAM can differ at dump time for runtime reasons (tile animation, palette cycles); those
differences are reported per map, not counted as decode errors.

Run: uv run python tools/verify_rooms.py [mapid ...]   (default: all 127; exit 1 if grid or stamps differ)
"""
from __future__ import annotations

import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from soe import room as R  # noqa: E402
from soe import snescall  # noqa: E402
from soe.rom import Rom  # noqa: E402

ROM_PATH = Path(__file__).resolve().parents[1] / "Secret of Evermore (Europe).sfc"


def _u16(b: bytes, o: int) -> int:
    return b[o] | b[o + 1] << 8


def compare(rom, mapid: int) -> dict:
    snescall.load_map_state(mapid)
    d = snescall.map_dir(mapid)
    wram = (d / "wram.bin").read_bytes()
    vram = (d / "vram.bin").read_bytes()
    cg = (d / "cgram.bin").read_bytes()
    rm = R.read_room(rom, mapid)
    n = rm.width * rm.height
    base = 0x10000
    valid = {2 * n + 8 * k for k in range(len(rm.stamps))}
    diff = [_u16(wram, base + 2 * i) for i in range(n) if _u16(wram, base + 2 * i) != rm.grid[i]]
    grid_bad = sum(1 for v in diff if v not in valid)
    patched = len(diff) - grid_bad
    stamp_bad = 0
    for k, (b1, b2, col) in enumerate(rm.stamps):
        o = base + 2 * n + 8 * k
        if (_u16(wram, o), _u16(wram, o + 2), _u16(wram, o + 4)) != (b1, b2, col):
            stamp_bad += 1
    chars = R.characters(rom, rm)
    filled = set()
    for slot in range(min(256, len(rm.graphics))):
        c = R.slot_chr(slot)
        filled.update(c + dc for dc in (0, 1, 16, 17))
    anim_slots = set(range(len(rm.graphics) - len(rm.animation_graphics), len(rm.graphics)))
    anim_tiles = {R.slot_chr(s) + dc for s in anim_slots for dc in (0, 1, 16, 17)}
    chr_bad = [t for t in sorted(filled) if t * 32 + 32 <= len(chars)
               and chars[t * 32:t * 32 + 32] != vram[R.CHAR_BASE + t * 32:R.CHAR_BASE + t * 32 + 32]]
    pal_bad = 0
    for row, colors in enumerate(R.palettes(rom, rm), start=1):
        pal_bad += sum(1 for k, c in enumerate(colors) if k and _u16(cg, 32 * row + 2 * k) & 0x7FFF != c & 0x7FFF)
    return dict(map=mapid, w=rm.width, h=rm.height, grid_bad=grid_bad, patched=patched, stamps=len(rm.stamps), stamp_bad=stamp_bad,
                chr_tiles=len(filled), chr_bad=len(chr_bad), chr_bad_anim=sum(1 for t in chr_bad if t in anim_tiles),
                pal_bad=pal_bad)


def main(argv: list[str]) -> int:
    rom = Rom(ROM_PATH)
    ids = [int(a) for a in argv] or list(range(127))
    fails = 0
    print("map  size    grid(patched)  stamps     chr(anim)        pal")
    for i in ids:
        try:
            r = compare(rom, i)
        except Exception as e:  # noqa: BLE001 - report and go on with the next map
            print(f"{i:3d}  ERROR {e}")
            fails += 1
            continue
        bad = r["grid_bad"] or r["stamp_bad"]
        fails += bool(bad)
        print(f"{i:3d}  {r['w']:3d}x{r['h']:<3d} {r['grid_bad']:5d}({r['patched']:4d})  {r['stamp_bad']:3d}/{r['stamps']:<4d} "
              f"{r['chr_bad']:4d}/{r['chr_tiles']:<4d}({r['chr_bad_anim']:3d})  {r['pal_bad']:3d}"
              f"{'  DIFF' if bad else ''}", flush=True)
    print(f"{len(ids) - fails}/{len(ids)} maps: grid and stamps byte-exact")
    return 1 if fails else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
