"""Disassemble a 65816 function by following its branches (not into JSR/JSL), listed by address.

    uv run python tools/fn_disasm.py <rom.sfc> <addr>[,m8][,x8] ...   (default 16-bit A and X)

A path ends at RTS/RTL/RTI and indirect jumps; JMP to an absolute address in the same bank is followed. REP/SEP
update M and X along each path. The last line lists the calls and jumps that leave the function.
"""
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from text_disasm import decode, fmt  # noqa: E402

rom = Path(sys.argv[1]).read_bytes()
for spec in sys.argv[2:]:
    parts = spec.split(",")
    start = int(parts[0], 16)
    m8 = "m8" in parts
    x8 = "x8" in parts
    seen = {}
    todo = [(start, m8, x8)]
    calls = set()
    while todo:
        a, m, x = todo.pop()
        for _ in range(400):
            if a in seen:
                break
            ln, mn, mode, val, nm, nx = decode(rom, a, m, x)
            seen[a] = fmt(a, ln, mn, mode, val, rom) + ("" if (m, x) == (False, False) else f"   ;m8={m} x8={x}")
            nxt = (a & 0xFF0000) | ((a + ln) & 0xFFFF)
            if mode in ("rel", "rell"):
                bits = 8 if mode == "rel" else 16
                d = val - (1 << bits) if val & (1 << (bits - 1)) else val
                tgt = (a & 0xFF0000) | ((a + ln + d) & 0xFFFF)
                if mn in ("BRA", "BRL"):
                    a, m, x = tgt, nm, nx
                    continue
                todo.append((tgt, nm, nx))
            if mn in ("JSR", "JSL"):
                calls.add((mn, val))
            if mn in ("RTS", "RTL", "RTI") or (mn == "JMP" and mode != "abs") or mn == "JML":
                if mn == "JMP" or mn == "JML":
                    calls.add((mn, val))
                break
            if mn == "JMP" and mode == "abs":
                calls.add(("JMP", val))
                a, m, x = (a & 0xFF0000) | val, nm, nx
                continue
            a, m, x = nxt, nm, nx
    print(f"; ==== {start:06X}")
    for a in sorted(seen):
        print(seen[a])
    print("; calls:", " ".join(f"{k} ${v:X}" for k, v in sorted(calls, key=lambda t: t[1])))
