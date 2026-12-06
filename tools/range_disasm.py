"""Disassemble a 65816 address range linearly (the listing behind the addresses in docs/combat.md).

    uv run python tools/range_disasm.py <rom.sfc> <from> <to> [m8] [x8]     (hex SNES addresses, default 16 bit)

REP/SEP change the register widths along the way. For code reached by branches use tools/fn_disasm.py.
"""
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from text_disasm import decode, fmt  # noqa: E402

rom = Path(sys.argv[1]).read_bytes()
addr, end = int(sys.argv[2], 16), int(sys.argv[3], 16)
m8, x8 = "m8" in sys.argv[4:], "x8" in sys.argv[4:]
while addr < end:
    length, mnemonic, mode, value, next_m, next_x = decode(rom, addr, m8, x8)
    print(fmt(addr, length, mnemonic, mode, value, rom))
    addr, m8, x8 = addr + length, next_m, next_x
