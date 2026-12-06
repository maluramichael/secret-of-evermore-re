"""Dump the ROM tables behind docs/ring-menu.md (Europe ROM).

    uv run python tools/field/ring_tables.py <rom.sfc>
"""
import math
import struct
import sys
from pathlib import Path

rom = Path(sys.argv[1]).read_bytes()


def byte(a):
    return rom[a & 0x3FFFFF]


def word(a):
    return byte(a) | byte(a + 1) << 8


def words(a, n):
    return " ".join(f"{word(a + 2 * i):04X}" for i in range(n))


def text(a):
    out = bytearray()
    while byte(a):
        out.append(byte(a))
        a += 1
    return out.decode("latin-1")


print("ring types (index = ring id / 2)")
print("  list in WRAM   $8E9920:", words(0x8E9920, 18))
print("  name handler   $8E9944:", words(0x8E9944, 18))
print("  flags ($05AB)  $8E9968:", words(0x8E9968, 18))
print("ring stacks (count, ring ids)")
for base in (0x8E998C, 0x8E9998, 0x8E99B4, 0x8E99C6):
    print(f"  ${base:06X}: {words(base + 2, word(base))}")

print("entries: table $8E8000 (word per id) -> descriptor name, icon animation, palette, parameter")
for i in range(0, 0x118, 2):
    d = 0x8E0000 | word(0x8E8000 + i)
    print(f"  ${i:03X} desc=$8E{d & 0xFFFF:04X} anim=${word(d + 2):04X} pal=$90{word(d + 4):04X} par=${word(d + 6):04X} "
          f"name=$C5{word(d):04X} {text(0xC50000 | word(d))}")

print("confirm jump tables")
print("  status ring $8EA444 (by parameter / 2):", words(0x8EA444, 9))
print("  alchemy     $8EA777:", words(0x8EA777, 36))
print("  items       $8EA873:", words(0x8EA873, 9))

print("inventory tables")
print("  weapon owned: byte address $C5000A,X and mask $C50026,X, X = 2..$1A")
for x in range(2, 0x1C, 2):
    print(f"    X=${x:02X}: ${word(0xC5000A + x):04X} & ${word(0xC50026 + x):02X}")
print("  alchemy slot value -> entry id $C50215:", words(0xC50215, 35))
print("  consumable $2315+n -> entry id $C50114:", words(0xC50114, 8))
print("  ammo power records $C43ECE:", " ".join(str(word(0xC40000 + word(0xC43ECE + i))) for i in range(0, 6, 2)))
print("  equipped marker metasprites $C500DB:",
      " ".join(f"${byte(0xC500DD + i):02X}{word(0xC500DB + i):04X}" for i in range(0, 15, 3)))

print("window styles")
print("  frame tiles $C4:xxxx by $0B17 ($8CB025):", words(0x8CB025, 11))
print("  frame colours  by $0B17 ($8CB03B):", words(0x8CB03B, 11))
print("  button setup $0B25/$0B23 by $0B21 ($8D9EFE):", words(0x8D9EFE, 4))
print(f"  sound mode parameter of command $16 ($C50008): mono ${byte(0xC50008):02X}, stereo ${byte(0xC50009):02X}")

sine = [struct.unpack_from("<h", rom, 0x0088A3 + 2 * i)[0] for i in range(256)]
error = max(abs(v - round(256 * math.sin(2 * math.pi * i / 256))) for i, v in enumerate(sine))
print(f"sine $8088A3: 256 words, amplitude $100, largest difference to a rounded sine {error}")
