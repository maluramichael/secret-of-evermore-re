"""Turn an instruction trace (tools/mesen/movement_exec_trace.lua, exec.txt) into readable 65816 code.

    uv run python tools/exec_listing.py <rom.sfc> <exec.txt> flow [from_pc] [count]   # executed order, with registers
    uv run python tools/exec_listing.py <rom.sfc> <exec.txt> listing [lo-hi]          # unique PCs sorted, with hit counts

The M and X flags come from the traced P register, so immediate operands decode correctly on every path.
"""
from __future__ import annotations

import sys
from collections import Counter
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from text_disasm import decode, fmt  # noqa: E402


def records(path: Path):
    frame = 0
    for line in path.read_text().splitlines():
        if line.startswith("F "):
            frame = int(line[2:])
            continue
        f = line.split()
        if len(f) < 8:
            continue
        yield frame, int(f[0], 16), int(f[1], 16), f[2], f[3], f[4], f[5], f[6]


def text(rom: bytes, pc: int, p: int) -> str:
    length, mn, mode, val, _, _ = decode(rom, pc, bool(p & 0x20), bool(p & 0x10))
    return fmt(pc, length, mn, mode, val, rom)


def main(argv):
    rom = Path(argv[1]).read_bytes()
    recs = list(records(Path(argv[2])))
    what = argv[3]
    if what == "flow":
        start = int(argv[4], 16) if len(argv) > 4 else None
        count = int(argv[5]) if len(argv) > 5 else 400
        on = start is None
        n = 0
        for frame, pc, p, a, x, y, d, dbr in recs:
            if not on and pc == start:
                on = True
            if not on:
                continue
            print(f"{frame:3d} {text(rom, pc, p):<44} A={a} X={x} Y={y} P={p:02X} D={d} B={dbr}")
            n += 1
            if n >= count:
                break
    elif what == "calls":
        max_depth = int(argv[4]) if len(argv) > 4 else 6
        depth = 0
        frame_seen = None
        for frame, pc, p, a, x, y, d, dbr in recs:
            if frame != frame_seen:
                print(f"F {frame}")
                frame_seen = frame
            _, mn, mode, val, _, _ = decode(rom, pc, bool(p & 0x20), bool(p & 0x10))
            if mn in ("JSL", "JSR"):
                tgt = val if mn == "JSL" else (pc & 0xFF0000) | val
                if mn == "JSR" and mode == "absix":
                    tgt = -1
                if depth < max_depth:
                    where = f"{tgt:06X}" if tgt >= 0 else "indirect"
                    print("  " * depth + f"{pc:06X} {mn} {where}  A={a} X={x} Y={y}")
                depth += 1
            elif mn in ("RTL", "RTS", "RTI"):
                depth = max(0, depth - 1)
            elif mn in ("JMP", "JML") and mode in ("absix", "absi", "absil") and depth < max_depth:
                print("  " * depth + f"{pc:06X} {mn} indirect  A={a} X={x} Y={y}")
    else:
        lo, hi = 0, 0xFFFFFF
        if len(argv) > 4:
            a, b = argv[4].split("-")
            lo, hi = int(a, 16), int(b, 16)
        hits = Counter()
        flags = {}
        for _, pc, p, *_ in recs:
            if lo <= pc <= hi:
                hits[pc] += 1
                flags.setdefault(pc, p)
        prev_end = None
        for pc in sorted(hits):
            if prev_end is not None and pc != prev_end:
                print("        ...")
            print(f"{hits[pc]:5d}  {text(rom, pc, flags[pc])}")
            length = decode(rom, pc, bool(flags[pc] & 0x20), bool(flags[pc] & 0x10))[0]
            prev_end = (pc & 0xFF0000) | ((pc + length) & 0xFFFF)


if __name__ == "__main__":
    main(sys.argv)
