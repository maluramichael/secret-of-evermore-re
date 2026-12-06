"""Find absolute, long and immediate references in the ROM (entry points for docs/ring-menu.md).

    uv run python tools/field/ring_xref.py <rom.sfc> ref <hexaddr> ...   # opcodes whose operand is the address
    uv run python tools/field/ring_xref.py <rom.sfc> str <text> ...      # file offsets of ASCII strings
    uv run python tools/field/ring_xref.py <rom.sfc> call <hexaddr24>    # JSR (same bank) and JSL to a routine
"""
import sys
from pathlib import Path

rom = Path(sys.argv[1]).read_bytes()
ABS = {0xAD: "LDA", 0x8D: "STA", 0x9C: "STZ", 0x2C: "BIT", 0x0C: "TSB", 0x1C: "TRB", 0xAE: "LDX", 0x8E: "STX",
       0xAC: "LDY", 0x8C: "STY", 0xCD: "CMP", 0xBD: "LDA,X", 0x9D: "STA,X", 0xB9: "LDA,Y", 0x99: "STA,Y",
       0x2D: "AND", 0x0D: "ORA", 0x6D: "ADC", 0xED: "SBC", 0xEE: "INC", 0xCE: "DEC", 0xA9: "LDA#", 0xA2: "LDX#",
       0xA0: "LDY#"}
LONG = {0xAF: "LDA.l", 0x8F: "STA.l", 0xBF: "LDA.l,X", 0x9F: "STA.l,X"}


def snes(off):
    return (0x80 if off & 0xFFFF >= 0x8000 else 0xC0) << 16 | off


kind = sys.argv[2]
for arg in sys.argv[3:]:
    print(f"== {arg}")
    if kind == "str":
        i = rom.find(arg.encode())
        while i >= 0:
            print(f"  file {i:06X}  snes {snes(i):06X}  after: {rom[i:i + len(arg) + 8]!r}")
            i = rom.find(arg.encode(), i + 1)
    elif kind == "ref":
        a = int(arg, 16)
        lo, hi = a & 0xFF, (a >> 8) & 0xFF
        i = rom.find(bytes([lo, hi]), 1)
        while i >= 0:
            op = rom[i - 1]
            if op in ABS:
                print(f"  {snes(i - 1):06X} {ABS[op]}")
            if op in LONG and rom[i + 2] in (0x7E, 0x00, 0x80):
                print(f"  {snes(i - 1):06X} {LONG[op]} bank {rom[i + 2]:02X}")
            i = rom.find(bytes([lo, hi]), i + 1)
    elif kind == "call":
        a = int(arg, 16)
        bank, lo, hi = (a >> 16) & 0x7F, a & 0xFF, (a >> 8) & 0xFF
        i = rom.find(bytes([lo, hi]), 1)
        while i >= 0:
            op = rom[i - 1]
            if op in (0x20, 0x4C) and ((i - 1) >> 16) == (bank & 0x3F):
                print(f"  {snes(i - 1):06X} {'JSR' if op == 0x20 else 'JMP'}")
            if op in (0x22, 0x5C) and rom[i + 2] & 0x7F == bank:
                print(f"  {snes(i - 1):06X} {'JSL' if op == 0x22 else 'JML'}")
            i = rom.find(bytes([lo, hi]), i + 1)
