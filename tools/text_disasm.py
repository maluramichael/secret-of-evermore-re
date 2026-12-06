"""Minimal 65816 disassembler for the text routines (HiROM, no copier header).

Used to find the Europe text engine: locate a US routine that reads a known table, then find
the Europe routine with the same instruction stream (operands masked) and read its operands.

    uv run python tools/text_disasm.py <rom.sfc> <snes_addr_hex> [count] [m8|m16] [x8|x16]

REP/SEP update the M and X flags while disassembling; branches do not (linear sweep).
"""
from __future__ import annotations

import sys
from pathlib import Path

# (mnemonic, mode) per opcode. Modes: imp, imm_m, imm_x, imm8, dp, dpx, dpy, dpi, dpil, dpix, dpiy,
# dpily, abs, absx, absy, absl, abslx, absi, absix, absil, sr, sriy, rel, rell, bm (block move)
_OPS = {}


def _def(table: str):
    for line in table.strip().splitlines():
        for cell in line.split(";"):
            cell = cell.strip()
            if not cell:
                continue
            op, mn, mode = cell.split()
            _OPS[int(op, 16)] = (mn, mode)


_def("""
00 BRK imm8; 01 ORA dpix; 02 COP imm8; 03 ORA sr; 04 TSB dp; 05 ORA dp; 06 ASL dp; 07 ORA dpil
08 PHP imp; 09 ORA imm_m; 0A ASL imp; 0B PHD imp; 0C TSB abs; 0D ORA abs; 0E ASL abs; 0F ORA absl
10 BPL rel; 11 ORA dpiy; 12 ORA dpi; 13 ORA sriy; 14 TRB dp; 15 ORA dpx; 16 ASL dpx; 17 ORA dpily
18 CLC imp; 19 ORA absy; 1A INC imp; 1B TCS imp; 1C TRB abs; 1D ORA absx; 1E ASL absx; 1F ORA abslx
20 JSR abs; 21 AND dpix; 22 JSL absl; 23 AND sr; 24 BIT dp; 25 AND dp; 26 ROL dp; 27 AND dpil
28 PLP imp; 29 AND imm_m; 2A ROL imp; 2B PLD imp; 2C BIT abs; 2D AND abs; 2E ROL abs; 2F AND absl
30 BMI rel; 31 AND dpiy; 32 AND dpi; 33 AND sriy; 34 BIT dpx; 35 AND dpx; 36 ROL dpx; 37 AND dpily
38 SEC imp; 39 AND absy; 3A DEC imp; 3B TSC imp; 3C BIT absx; 3D AND absx; 3E ROL absx; 3F AND abslx
40 RTI imp; 41 EOR dpix; 42 WDM imm8; 43 EOR sr; 44 MVP bm; 45 EOR dp; 46 LSR dp; 47 EOR dpil
48 PHA imp; 49 EOR imm_m; 4A LSR imp; 4B PHK imp; 4C JMP abs; 4D EOR abs; 4E LSR abs; 4F EOR absl
50 BVC rel; 51 EOR dpiy; 52 EOR dpi; 53 EOR sriy; 54 MVN bm; 55 EOR dpx; 56 LSR dpx; 57 EOR dpily
58 CLI imp; 59 EOR absy; 5A PHY imp; 5B TCD imp; 5C JML absl; 5D EOR absx; 5E LSR absx; 5F EOR abslx
60 RTS imp; 61 ADC dpix; 62 PER rell; 63 ADC sr; 64 STZ dp; 65 ADC dp; 66 ROR dp; 67 ADC dpil
68 PLA imp; 69 ADC imm_m; 6A ROR imp; 6B RTL imp; 6C JMP absi; 6D ADC abs; 6E ROR abs; 6F ADC absl
70 BVS rel; 71 ADC dpiy; 72 ADC dpi; 73 ADC sriy; 74 STZ dpx; 75 ADC dpx; 76 ROR dpx; 77 ADC dpily
78 SEI imp; 79 ADC absy; 7A PLY imp; 7B TDC imp; 7C JMP absix; 7D ADC absx; 7E ROR absx; 7F ADC abslx
80 BRA rel; 81 STA dpix; 82 BRL rell; 83 STA sr; 84 STY dp; 85 STA dp; 86 STX dp; 87 STA dpil
88 DEY imp; 89 BIT imm_m; 8A TXA imp; 8B PHB imp; 8C STY abs; 8D STA abs; 8E STX abs; 8F STA absl
90 BCC rel; 91 STA dpiy; 92 STA dpi; 93 STA sriy; 94 STY dpx; 95 STA dpx; 96 STX dpy; 97 STA dpily
98 TYA imp; 99 STA absy; 9A TXS imp; 9B TXY imp; 9C STZ abs; 9D STA absx; 9E STZ absx; 9F STA abslx
A0 LDY imm_x; A1 LDA dpix; A2 LDX imm_x; A3 LDA sr; A4 LDY dp; A5 LDA dp; A6 LDX dp; A7 LDA dpil
A8 TAY imp; A9 LDA imm_m; AA TAX imp; AB PLB imp; AC LDY abs; AD LDA abs; AE LDX abs; AF LDA absl
B0 BCS rel; B1 LDA dpiy; B2 LDA dpi; B3 LDA sriy; B4 LDY dpx; B5 LDA dpx; B6 LDX dpy; B7 LDA dpily
B8 CLV imp; B9 LDA absy; BA TSX imp; BB TYX imp; BC LDY absx; BD LDA absx; BE LDX absy; BF LDA abslx
C0 CPY imm_x; C1 CMP dpix; C2 REP imm8; C3 CMP sr; C4 CPY dp; C5 CMP dp; C6 DEC dp; C7 CMP dpil
C8 INY imp; C9 CMP imm_m; CA DEX imp; CB WAI imp; CC CPY abs; CD CMP abs; CE DEC abs; CF CMP absl
D0 BNE rel; D1 CMP dpiy; D2 CMP dpi; D3 CMP sriy; D4 PEI dp; D5 CMP dpx; D6 DEC dpx; D7 CMP dpily
D8 CLD imp; D9 CMP absy; DA PHX imp; DB STP imp; DC JML absil; DD CMP absx; DE DEC absx; DF CMP abslx
E0 CPX imm_x; E1 SBC dpix; E2 SEP imm8; E3 SBC sr; E4 CPX dp; E5 SBC dp; E6 INC dp; E7 SBC dpil
E8 INX imp; E9 SBC imm_m; EA NOP imp; EB XBA imp; EC CPX abs; ED SBC abs; EE INC abs; EF SBC absl
F0 BEQ rel; F1 SBC dpiy; F2 SBC dpi; F3 SBC sriy; F4 PEA abs; F5 SBC dpx; F6 INC dpx; F7 SBC dpily
F8 SED imp; F9 SBC absy; FA PLX imp; FB XCE imp; FC JSR absix; FD SBC absx; FE INC absx; FF SBC abslx
""")

_LEN = {"imp": 0, "imm8": 1, "dp": 1, "dpx": 1, "dpy": 1, "dpi": 1, "dpil": 1, "dpix": 1, "dpiy": 1,
        "dpily": 1, "sr": 1, "sriy": 1, "rel": 1, "abs": 2, "absx": 2, "absy": 2, "absi": 2, "absix": 2,
        "absil": 2, "rell": 2, "bm": 2, "absl": 3, "abslx": 3}
_FMT = {"imp": "", "imm8": "#${:02X}", "imm_m": "#${:0{w}X}", "imm_x": "#${:0{w}X}", "dp": "${:02X}",
        "dpx": "${:02X},X", "dpy": "${:02X},Y", "dpi": "(${:02X})", "dpil": "[${:02X}]",
        "dpix": "(${:02X},X)", "dpiy": "(${:02X}),Y", "dpily": "[${:02X}],Y", "sr": "${:02X},S",
        "sriy": "(${:02X},S),Y", "abs": "${:04X}", "absx": "${:04X},X", "absy": "${:04X},Y",
        "absi": "(${:04X})", "absix": "(${:04X},X)", "absil": "[${:04X}]", "absl": "${:06X}",
        "abslx": "${:06X},X"}


def snes_to_file(addr: int) -> int:
    """HiROM: banks $C0-$FF and $40-$7D map linearly, $00-$3F/$80-$BF only the upper half."""
    return addr & 0x3FFFFF


def file_to_snes(off: int) -> int:
    return 0xC00000 | off


def decode(data: bytes, addr: int, m8: bool = True, x8: bool = True):
    """One instruction at SNES address `addr`. Returns (length, mnemonic, mode, operand, new_m8, new_x8)."""
    o = snes_to_file(addr)
    op = data[o]
    mn, mode = _OPS[op]
    if mode == "imm_m":
        n = 1 if m8 else 2
    elif mode == "imm_x":
        n = 1 if x8 else 2
    else:
        n = _LEN[mode]
    val = int.from_bytes(data[o + 1:o + 1 + n], "little") if n else None
    if mn == "REP":
        m8 = m8 and not (val & 0x20)
        x8 = x8 and not (val & 0x10)
    elif mn == "SEP":
        m8 = m8 or bool(val & 0x20)
        x8 = x8 or bool(val & 0x10)
    return 1 + n, mn, mode, val, m8, x8


def fmt(addr: int, length: int, mn: str, mode: str, val, data: bytes) -> str:
    o = snes_to_file(addr)
    raw = data[o:o + length].hex(" ").upper()
    if mode in ("rel", "rell"):
        bits = 8 if mode == "rel" else 16
        d = val - (1 << bits) if val & (1 << (bits - 1)) else val
        tgt = (addr & 0xFF0000) | ((addr + length + d) & 0xFFFF)
        arg = f"${tgt:06X}"
    elif mode == "bm":
        arg = f"${val & 0xFF:02X},${val >> 8:02X}"
    elif mode in ("imm_m", "imm_x"):
        arg = _FMT[mode].format(val, w=(length - 1) * 2)
    else:
        arg = _FMT[mode].format(val) if val is not None else ""
    return f"{addr:06X}  {raw:<12} {mn} {arg}"


def disasm(data: bytes, addr: int, count: int = 40, m8: bool = True, x8: bool = True):
    """Linear sweep. Yields (addr, text, mnemonic, mode, operand)."""
    for _ in range(count):
        length, mn, mode, val, nm, nx = decode(data, addr, m8, x8)
        yield addr, fmt(addr, length, mn, mode, val, data), mn, mode, val
        m8, x8 = nm, nx
        addr = (addr & 0xFF0000) | ((addr + length) & 0xFFFF)


def main(argv):
    rom = Path(argv[1]).read_bytes()
    addr = int(argv[2], 16)
    count = int(argv[3]) if len(argv) > 3 else 40
    m8 = "m16" not in argv[4:]
    x8 = "x16" not in argv[4:]
    for _, text, *_ in disasm(rom, addr, count, m8, x8):
        print(text)


if __name__ == "__main__":
    main(sys.argv)
