"""Which tile graphic sits in a VRAM graphics slot? Searches all graphics of the tile table for the 128 bytes of a slot.

    uv run python tools/field/find_slot.py <vram.bin> <map> <slot>
"""
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2]))
from soe.rom import Rom  # noqa: E402
from soe import room as roommod  # noqa: E402
from soe.lz import decompress  # noqa: E402

ROOT = Path(__file__).resolve().parents[2]
rom = Rom(ROOT / "Secret of Evermore (Europe).sfc")
vram = Path(sys.argv[1]).read_bytes()
m, slot = int(sys.argv[2]), int(sys.argv[3])
r = roommod.read_room(rom, m)
c = roommod.slot_chr(slot)
want = b"".join(vram[0x4000 + (c + q) * 32:0x4000 + (c + q) * 32 + 32] for q in (0, 1, 16, 17))
print("room graphic for slot", slot, "=", r.graphics[slot] if slot < len(r.graphics) else None)
hits = []
for g in range(roommod.TILE_COUNT):
    try:
        blk, _ = decompress(rom.data, roommod.tile_offset(rom, g))
    except Exception:
        continue
    if bytes(blk[:128]) == want:
        hits.append(g)
print("graphics with this content:", hits[:20])
print("graphics ids of the room around:", r.graphics[max(0, slot - 3):slot + 4])
print("block-1 count", len(r.graphics) - len(r.animation_graphics), "anim", r.animation_graphics)
