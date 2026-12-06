"""Decode the APU uploads in a port-write log (tools/mesen/apu_probe.lua) and find each block in the ROM.

    uv run python -m soe.spc_upload <probe.txt> [rom.sfc]

The game talks to the IPL loader of the SPC700 (and to the driver's own copy of the same protocol):
a block starts with the ARAM address in $2142/$2143, a non-zero $2141 and a kick value in $2140;
each data byte is one 16-bit write to $2140/$2141 (index low, data high, so $2140 is written first);
$2141 = 0 ends the transfer and jumps to the address in $2142/$2143.
Prints one line per block: frame, ARAM address, length, ROM file offset (if the bytes occur
verbatim) and the first bytes.
"""
from __future__ import annotations

import re
import sys
from pathlib import Path


def decode(log: Path) -> list[tuple[int, int, list[int] | None]]:
    ws = []
    for line in log.read_text().splitlines():
        m = re.match(r"f=(\d+) w (\w+)=(\w+)", line)
        if m:
            ws.append((int(m.group(1)), int(m.group(2), 16) & 3, int(m.group(3), 16)))
    reg = [0, 0, 0, 0]
    blocks: list[tuple[int, int, list[int] | None]] = []
    cur: list[int] | None = None
    expect = None
    i = 0
    while i < len(ws):
        f, p, v = ws[i]
        reg[p] = v
        if p == 0:
            nxt = ws[i + 1] if i + 1 < len(ws) else None
            if cur is not None and v == expect and nxt and nxt[1] == 1:
                cur.append(nxt[2])
                reg[1] = nxt[2]
                expect = (expect + 1) & 0xFF
                i += 2
                continue
            addr = reg[2] | reg[3] << 8
            if reg[1] != 0:
                cur = []
                blocks.append((f, addr, cur))
                expect = 0
            else:
                blocks.append((f, addr, None))
                cur = None
                expect = None
        i += 1
    return blocks


def main() -> None:
    log = Path(sys.argv[1])
    rom = Path(sys.argv[2] if len(sys.argv) > 2 else Path(__file__).resolve().parents[1] / "Secret of Evermore (Europe).sfc").read_bytes()
    for f, a, d in decode(log):
        if d is None:
            print(f"f={f} jump {a:04X}")
            continue
        j = rom.find(bytes(d)) if len(d) >= 3 else -2
        where = f"{j:06X}" if j >= 0 else ("-" if j == -1 else "short")
        print(f"f={f} block {a:04X} len={len(d):5d} rom={where} {bytes(d[:8]).hex()}")


if __name__ == "__main__":
    main()
