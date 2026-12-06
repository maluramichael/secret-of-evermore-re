"""Save files (SRAM) of the Europe ROM: layout, checksum, reading and writing slots.

Found at the game's code (details in docs/save.md):

    SRAM       $30:6000-$30:7FFF (8 KiB, file offset 0 = $306000)
    $306000    sound option 0/1: index into $C5:0008, sent to the sound driver as command $16 ($808C2E),
               toggled with Select in the options menu ($8D9E5C), set to 1 at boot when no slot is valid
    $306001    last used slot * 2 (written by load $8DCB9E and save $8DD125)
    slots      four, bases from the table $C5:0000: $6002, $6333, $6664, $6995 (0x331 bytes each)
    slot       +0x000 checksum (u16), +0x002 .. +0x330 data (815 bytes), written by $8DAF89, read by $8DB2B1
    checksum   $8DB22F, see checksum()
    valid      $8DC663: checks all four slots, returns bit n set for each slot whose checksum matches ($0B39)

    python -m soe.save info <sram.bin>
    python -m soe.save make-save <out dir> --state <savestate.mss> [--slot N] [--label TEXT]
    python -m soe.save run-sram <out dir> --sram <sram.bin> --input F:buttons,... --dump F,... [--last F]
"""
from __future__ import annotations

import argparse
import sys
from dataclasses import dataclass
from pathlib import Path

SRAM_SIZE = 0x2000
SRAM_BASE = 0x6000                    # $30:6000 is SRAM offset 0
SLOT_TABLE = 0x050000                 # $C5:0000, four u16 slot bases
SLOT_SIZE = 0x331
SLOT_DATA = 0x32F                     # bytes covered by the checksum (LDY #$032F at $8DC677 / $8DB220)
SLOT_BASES = (0x6002, 0x6333, 0x6664, 0x6995)

# Slot layout as $8DAF89 writes it (offset in the slot, size, WRAM source). Strings are copied with $80B148
# (up to and including the terminating 0); the size is the space up to the next field. Sources in the low
# 8 KiB are read through the mirror in bank $30 (DB = $30); sources like $4F29 are read the same way and
# land on open bus in bank $30 (the game stores whatever the bus holds there).
FIELDS = [
    (0x002, 0x24, "location string ([$22], given by the caller of the save menu)"),
    (0x026, 0x24, "$7E:2210 boy's name"),
    (0x04A, 0x24, "$7E:2234 dog's name"),
    (0x06E, 0x02, "$7E:4EB3"),
    (0x070, 0x18, "$7E:4ECF-$7E:4EE6 (12 words, boy entity +0x46)"),
    (0x088, 0x06, "$7E:4F23, $4F25, $4F27"),
    (0x08E, 0x02, "$0A35"),
    (0x090, 0x0B, "$0A3F, $0A41, $0A43, $0A45, $0A47, $0A49 (byte), $0A4A"),
    (0x09D, 0x04, "$0A50, $0A52"),
    (0x0A1, 0x0E, "$4F29-$4F35 (bank $30: open bus)"),
    (0x0AF, 0x02, "$7E:4F61"),
    (0x0B1, 0x18, "$7E:4F7D-$7E:4F94 (12 words, dog entity +0x46)"),
    (0x0C9, 0x06, "$7E:4FD1, $4FD3, $4FD5"),
    (0x0CF, 0x02, "$0A7F"),
    (0x0D1, 0x0B, "$0A89, $0A8B, $0A8D, $0A8F, $0A91, $0A93 (byte), $0A94"),
    (0x0DE, 0x04, "$0A9A, $0A9C"),
    (0x0E2, 0x0E, "$4FD7-$4FE3 (bank $30: open bus)"),
    (0x0F0, 0x65, "$00:0ABA-$0B1E"),
    (0x155, 0xA2, "$7E:2F52-$7E:2FF3"),
    (0x1F7, 0x92, "$7E:2258-$7E:22E9"),
    (0x289, 0x5C, "$7E:22FF-$7E:235A"),
    (0x2E5, 0x2C, "$7E:2361-$7E:238C"),
    (0x311, 0x20, "$7E:2513-$7E:2532"),
]

ROOT = Path(__file__).resolve().parent.parent


def checksum(data: bytes) -> int:
    """$8DB22F over `data` (the 815 bytes after the checksum word): A = $16FF; for the first byte an 8-bit
    ADC with carry clear, then per byte a 16-bit ASL followed by an 8-bit ADC that uses the ASL's carry."""
    a = 0x16FF
    carry = 0
    for i, b in enumerate(data):
        if i:
            carry = (a >> 15) & 1
            a = (a << 1) & 0xFFFF
        s = (a & 0xFF) + b + carry
        a = (a & 0xFF00) | (s & 0xFF)
        carry = s >> 8
    return a


@dataclass
class Slot:
    index: int
    valid: bool
    stored: int
    computed: int
    data: bytes                       # 815 bytes after the checksum

    def string(self, offset: int) -> bytes:
        raw = self.data[offset - 2:]
        return raw[:raw.index(0)] if 0 in raw else raw

    @property
    def location(self) -> bytes:
        return self.string(0x002)

    @property
    def boy(self) -> bytes:
        return self.string(0x026)

    @property
    def dog(self) -> bytes:
        return self.string(0x04A)


def slots(sram: bytes) -> list[Slot]:
    out = []
    for k, base in enumerate(SLOT_BASES):
        o = base - SRAM_BASE
        stored = sram[o] | sram[o + 1] << 8
        data = bytes(sram[o + 2:o + 2 + SLOT_DATA])
        c = checksum(data)
        out.append(Slot(k, c == stored, stored, c, data))
    return out


def write_slot(sram: bytearray, k: int, data: bytes) -> None:
    """Put 815 data bytes into slot k and set the checksum, as $8DB21E-$8DB229 does."""
    assert len(data) == SLOT_DATA
    o = SLOT_BASES[k] - SRAM_BASE
    sram[o + 2:o + 2 + SLOT_DATA] = data
    c = checksum(data)
    sram[o] = c & 0xFF
    sram[o + 1] = c >> 8


def _run(lua: str, env: dict, timeout: int = 900) -> int:
    from . import title
    p = title.run_mesen(ROOT / "tools" / "mesen" / lua, env, timeout=timeout)
    sys.stderr.write(p.stderr.decode("utf-8", "replace"))
    return p.returncode


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(prog="python -m soe.save")
    sub = ap.add_subparsers(dest="cmd", required=True)
    i = sub.add_parser("info")
    i.add_argument("sram")
    m = sub.add_parser("make-save")
    m.add_argument("out")
    m.add_argument("--state", required=True)
    m.add_argument("--slot", type=int, default=0)
    m.add_argument("--label", default="Probe")
    r = sub.add_parser("run-sram")
    r.add_argument("out")
    r.add_argument("--sram", required=True)
    r.add_argument("--input", default="")
    r.add_argument("--dump", default="")
    r.add_argument("--last", type=int, default=3000)
    a = ap.parse_args(argv)
    if a.cmd == "info":
        sram = Path(a.sram).read_bytes()
        print(f"$306000 = {sram[0]:02X}, $306001 = {sram[1]:02X}")
        for s in slots(sram):
            print(f"slot {s.index}: {'valid' if s.valid else 'empty/invalid'} (stored {s.stored:04X}, "
                  f"computed {s.computed:04X}) location={s.location!r} boy={s.boy!r} dog={s.dog!r}")
        return 0
    out = Path(a.out)
    out.mkdir(parents=True, exist_ok=True)
    env = {"SOE_OUT": str(out).replace("\\", "/").rstrip("/") + "/"}
    if a.cmd == "make-save":
        env.update(SOE_STATE=str(Path(a.state)), SOE_SLOT=str(a.slot), SOE_LABEL=a.label)
    else:
        env.update(SOE_SRAM=str(Path(a.sram)), SOE_INPUT=a.input, SOE_DUMP=a.dump, SOE_LAST=str(a.last))
    return _run("save_probe.lua", env)


if __name__ == "__main__":
    sys.exit(main())
