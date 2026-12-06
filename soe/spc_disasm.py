"""SPC700 disassembler for the sound driver in an APU dump (64 KiB ARAM).

    uv run python -m soe.spc_disasm <aram.bin> <start_hex> <end_hex>

Prints one instruction per line: address, bytes, mnemonic, operands and the base cycle count
(branch taken adds 2 cycles, see CYCLES). Operand syntax follows the usual SPC700 notation:
`d` direct page, `!a` absolute, `#i` immediate, `(X)` indirect, `[d+X]`, `[d]+Y`, `m.b` bit address.
"""
from __future__ import annotations

import sys

# (mnemonic template, length). Placeholders: {d} dp byte, {d2} second dp byte, {a} 16-bit abs,
# {i} immediate, {r} rel branch target, {mb} mem.bit, {n} implicit.
OPS: dict[int, tuple[str, int]] = {}
CYCLES: dict[int, int] = {}


def _op(code: int, text: str, length: int, cycles: int) -> None:
    OPS[code] = (text, length)
    CYCLES[code] = cycles


_ALU = ["OR", "AND", "EOR", "CMP", "ADC", "SBC"]
for k, m in enumerate(_ALU):
    b = k * 0x20
    _op(b + 0x04, f"{m} A,{{d}}", 2, 3)
    _op(b + 0x14, f"{m} A,{{d}}+X", 2, 4)
    _op(b + 0x05, f"{m} A,!{{a}}", 3, 4)
    _op(b + 0x15, f"{m} A,!{{a}}+X", 3, 5)
    _op(b + 0x06, f"{m} A,(X)", 1, 3)
    _op(b + 0x16, f"{m} A,!{{a}}+Y", 3, 5)
    _op(b + 0x07, f"{m} A,[{{d}}+X]", 2, 6)
    _op(b + 0x17, f"{m} A,[{{d}}]+Y", 2, 6)
    _op(b + 0x08, f"{m} A,#{{i}}", 2, 2)
    _op(b + 0x18, f"{m} {{d2}},#{{i}}", 3, 5 if m != "CMP" else 5)
    _op(b + 0x09, f"{m} {{d2}},{{d}}", 3, 6 if m != "CMP" else 6)
    _op(b + 0x19, f"{m} (X),(Y)", 1, 5)
# CMP dd,ds / CMP d,#i / CMP (X),(Y) are one cycle shorter (no write back).
CYCLES[0x69] = 6; CYCLES[0x78] = 5; CYCLES[0x79] = 5
CYCLES[0x09] = CYCLES[0x29] = CYCLES[0x49] = CYCLES[0x89] = CYCLES[0xA9] = 6
CYCLES[0x18] = CYCLES[0x38] = CYCLES[0x58] = CYCLES[0x98] = CYCLES[0xB8] = 5

_op(0xC4, "MOV {d},A", 2, 4); _op(0xD4, "MOV {d}+X,A", 2, 5)
_op(0xC5, "MOV !{a},A", 3, 5); _op(0xD5, "MOV !{a}+X,A", 3, 6)
_op(0xC6, "MOV (X),A", 1, 4); _op(0xD6, "MOV !{a}+Y,A", 3, 6)
_op(0xC7, "MOV [{d}+X],A", 2, 7); _op(0xD7, "MOV [{d}]+Y,A", 2, 7)
_op(0xC8, "CMP X,#{i}", 2, 2); _op(0xD8, "MOV {d},X", 2, 4)
_op(0xC9, "MOV !{a},X", 3, 5); _op(0xD9, "MOV {d}+Y,X", 2, 5)
_op(0xE4, "MOV A,{d}", 2, 3); _op(0xF4, "MOV A,{d}+X", 2, 4)
_op(0xE5, "MOV A,!{a}", 3, 4); _op(0xF5, "MOV A,!{a}+X", 3, 5)
_op(0xE6, "MOV A,(X)", 1, 3); _op(0xF6, "MOV A,!{a}+Y", 3, 5)
_op(0xE7, "MOV A,[{d}+X]", 2, 6); _op(0xF7, "MOV A,[{d}]+Y", 2, 6)
_op(0xE8, "MOV A,#{i}", 2, 2); _op(0xF8, "MOV X,{d}", 2, 3)
_op(0xE9, "MOV X,!{a}", 3, 4); _op(0xF9, "MOV X,{d}+Y", 2, 4)
_op(0xCB, "MOV {d},Y", 2, 4); _op(0xDB, "MOV {d}+X,Y", 2, 5)
_op(0xEB, "MOV Y,{d}", 2, 3); _op(0xFB, "MOV Y,{d}+X", 2, 4)
_op(0xCC, "MOV !{a},Y", 3, 5); _op(0xEC, "MOV Y,!{a}", 3, 4)
_op(0x8F, "MOV {d2},#{i}", 3, 5); _op(0xFA, "MOV {d2},{d}", 3, 5)
_op(0xAF, "MOV (X)+,A", 1, 4); _op(0xBF, "MOV A,(X)+", 1, 4)
_op(0x5D, "MOV X,A", 1, 2); _op(0x7D, "MOV A,X", 1, 2); _op(0xDD, "MOV A,Y", 1, 2); _op(0xFD, "MOV Y,A", 1, 2)
_op(0x9D, "MOV X,SP", 1, 2); _op(0xBD, "MOV SP,X", 1, 2)
_op(0x8D, "MOV Y,#{i}", 2, 2); _op(0xCD, "MOV X,#{i}", 2, 2)
_op(0xAD, "CMP Y,#{i}", 2, 2)
_op(0x1E, "CMP X,!{a}", 3, 4); _op(0x3E, "CMP X,{d}", 2, 3)
_op(0x5E, "CMP Y,!{a}", 3, 4); _op(0x7E, "CMP Y,{d}", 2, 3)

for k, m in enumerate(["ASL", "ROL", "LSR", "ROR"]):
    b = k * 0x20
    _op(b + 0x0B, f"{m} {{d}}", 2, 4); _op(b + 0x1B, f"{m} {{d}}+X", 2, 5)
    _op(b + 0x0C, f"{m} !{{a}}", 3, 5); _op(b + 0x1C, f"{m} A", 1, 2)
_op(0x8B, "DEC {d}", 2, 4); _op(0x9B, "DEC {d}+X", 2, 5); _op(0x8C, "DEC !{a}", 3, 5); _op(0x9C, "DEC A", 1, 2)
_op(0xAB, "INC {d}", 2, 4); _op(0xBB, "INC {d}+X", 2, 5); _op(0xAC, "INC !{a}", 3, 5); _op(0xBC, "INC A", 1, 2)
_op(0x1D, "DEC X", 1, 2); _op(0x3D, "INC X", 1, 2); _op(0xDC, "DEC Y", 1, 2); _op(0xFC, "INC Y", 1, 2)

_op(0x1A, "DECW {d}", 2, 6); _op(0x3A, "INCW {d}", 2, 6); _op(0x5A, "CMPW YA,{d}", 2, 4)
_op(0x7A, "ADDW YA,{d}", 2, 5); _op(0x9A, "SUBW YA,{d}", 2, 5); _op(0xBA, "MOVW YA,{d}", 2, 5)
_op(0xDA, "MOVW {d},YA", 2, 5)
_op(0xCF, "MUL YA", 1, 9); _op(0x9E, "DIV YA,X", 1, 12); _op(0xDF, "DAA A", 1, 3); _op(0xBE, "DAS A", 1, 3)
_op(0x9F, "XCN A", 1, 5)

_op(0x0A, "OR1 C,{mb}", 3, 5); _op(0x2A, "OR1 C,/{mb}", 3, 5); _op(0x4A, "AND1 C,{mb}", 3, 4)
_op(0x6A, "AND1 C,/{mb}", 3, 4); _op(0x8A, "EOR1 C,{mb}", 3, 5); _op(0xAA, "MOV1 C,{mb}", 3, 4)
_op(0xCA, "MOV1 {mb},C", 3, 6); _op(0xEA, "NOT1 {mb}", 3, 5)
_op(0x0E, "TSET1 !{a}", 3, 6); _op(0x4E, "TCLR1 !{a}", 3, 6)
for n in range(8):
    _op(0x02 + n * 0x20, f"SET1 {{d}}.{n}", 2, 4)
    _op(0x12 + n * 0x20, f"CLR1 {{d}}.{n}", 2, 4)
    _op(0x03 + n * 0x20, f"BBS {{d}}.{n},{{r2}}", 3, 5)
    _op(0x13 + n * 0x20, f"BBC {{d}}.{n},{{r2}}", 3, 5)
for n in range(16):
    _op(0x01 + n * 0x10, f"TCALL {n}", 1, 8)

for code, m in [(0x10, "BPL"), (0x30, "BMI"), (0x50, "BVC"), (0x70, "BVS"),
                (0x90, "BCC"), (0xB0, "BCS"), (0xD0, "BNE"), (0xF0, "BEQ")]:
    _op(code, f"{m} {{r}}", 2, 2)
_op(0x2F, "BRA {r}", 2, 4)
_op(0x2E, "CBNE {d},{r2}", 3, 5); _op(0xDE, "CBNE {d}+X,{r2}", 3, 6)
_op(0x6E, "DBNZ {d},{r2}", 3, 5); _op(0xFE, "DBNZ Y,{r}", 2, 4)
_op(0x5F, "JMP !{a}", 3, 3); _op(0x1F, "JMP [!{a}+X]", 3, 6)
_op(0x3F, "CALL !{a}", 3, 8); _op(0x4F, "PCALL {i}", 2, 6)
_op(0x6F, "RET", 1, 5); _op(0x7F, "RETI", 1, 6); _op(0x0F, "BRK", 1, 8)
_op(0x0D, "PUSH PSW", 1, 4); _op(0x2D, "PUSH A", 1, 4); _op(0x4D, "PUSH X", 1, 4); _op(0x6D, "PUSH Y", 1, 4)
_op(0x8E, "POP PSW", 1, 4); _op(0xAE, "POP A", 1, 4); _op(0xCE, "POP X", 1, 4); _op(0xEE, "POP Y", 1, 4)
for code, m, c in [(0x00, "NOP", 2), (0x20, "CLRP", 2), (0x40, "SETP", 2), (0x60, "CLRC", 2), (0x80, "SETC", 2),
                   (0xA0, "EI", 3), (0xC0, "DI", 3), (0xE0, "CLRV", 2), (0xED, "NOTC", 3),
                   (0xEF, "SLEEP", 3), (0xFF, "STOP", 3)]:
    _op(code, m, 1, c)

assert len(OPS) == 256, len(OPS)

# Taken branches cost 2 more cycles (BRA already counted as taken).
BRANCH_EXTRA = 2


def decode(mem: bytes, pc: int) -> tuple[str, int, int | None]:
    """(text, length, branch target or None) of the instruction at pc."""
    op = mem[pc]
    text, length = OPS[op]
    b1 = mem[(pc + 1) & 0xFFFF]
    b2 = mem[(pc + 2) & 0xFFFF]
    target = None
    if "{r}" in text:
        target = (pc + 2 + (b1 - 256 if b1 >= 128 else b1)) & 0xFFFF
    if "{r2}" in text:
        target = (pc + 3 + (b2 - 256 if b2 >= 128 else b2)) & 0xFFFF
    fields = {
        "d": f"${b1:02X}", "a": f"${b2 << 8 | b1:04X}", "i": f"${b1:02X}",
        "r": f"${target:04X}" if target is not None else "", "r2": f"${target:04X}" if target is not None else "",
        "mb": f"${(b2 << 8 | b1) & 0x1FFF:04X}.{(b2 << 8 | b1) >> 13}",
    }
    if "{d2}" in text:
        # op dd,ds and op d,#i: first byte is the source/immediate, second the destination.
        fields["d2"] = f"${b2:02X}"
    if op in (0x01, 0x11, 0x21, 0x31, 0x41, 0x51, 0x61, 0x71, 0x81, 0x91, 0xA1, 0xB1, 0xC1, 0xD1, 0xE1, 0xF1):
        pass
    if op == 0x4F:
        fields["i"] = f"$FF{b1:02X}"
    if op in (0x3F, 0x5F, 0x1F):
        target = b2 << 8 | b1 if op != 0x1F else None
    return text.format(**fields), length, target


def disasm(mem: bytes, start: int, end: int) -> list[str]:
    out = []
    pc = start
    while pc < end:
        text, length, _ = decode(mem, pc)
        raw = " ".join(f"{mem[(pc + k) & 0xFFFF]:02X}" for k in range(length))
        out.append(f"{pc:04X}  {raw:<9} {text:<22} ; {CYCLES[mem[pc]]}")
        pc += length
    return out


if __name__ == "__main__":
    data = open(sys.argv[1], "rb").read()
    for line in disasm(data, int(sys.argv[2], 16), int(sys.argv[3], 16)):
        print(line)
