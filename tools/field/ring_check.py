"""Check the palette rules of docs/ring-menu.md against a state dump taken with the ring open.

    uv run python tools/field/ring_check.py <rom.sfc> <wram before the ring> <cgram before> <cgram with the ring open>

CGRAM $11-$7F is the palette buffer $7E61A9 halved ($90D013: (c >> 1) & $3DEF), so colour cycles fall back to
their base colours. OBJ palette 0 comes from $90A952, palette 4 from $90A8F2.
"""
import struct
import sys
from pathlib import Path

rom = Path(sys.argv[1]).read_bytes()
buffer = struct.unpack_from("<111H", Path(sys.argv[2]).read_bytes(), 0x61A9)
before, ring = (struct.unpack("<256H", Path(p).read_bytes()) for p in sys.argv[3:5])


def table(addr):
    return struct.unpack_from("<15H", rom, (addr & 0x3FFFFF) + 2)


bad = [i for i in range(0x11, 0x80) if ring[i] != (buffer[i - 0x11] >> 1) & 0x3DEF]
print("BG halved $11-$7F:", "equal" if not bad else f"differs at {[hex(i) for i in bad]}")
for name, index, src in (("icons", 0x81, 0x90A950), ("grey", 0xC1, 0x90A8F0)):
    print(f"{name} CGRAM ${index:02X} = ${src + 2:06X}:", "equal" if ring[index:index + 15] == table(src) else "differs")
other = [i for i in range(256) if ring[i] != before[i] and not (0x11 <= i < 0x80 or 0x81 <= i < 0x90 or 0xC1 <= i < 0xD0)]
print("other changed entries:", [hex(i) for i in other])
