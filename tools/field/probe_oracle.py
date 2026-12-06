"""Compare oracle checkpoints on maps with the pure ROM decode of the room (soe/room.py).

    uv run python tools/field/probe_oracle.py <oracle-dir> [checkpoint-prefix ...]

For each checkpoint on a map: BG characters (VRAM $4000-$BFFF) per graphics slot, CGRAM rows 0-7, the BG1/BG2
tilemaps ($0000/$0800) against the room's stamps at the camera ($0059/$005B), and the scroll registers.
"""
import json
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2]))
from soe.rom import Rom  # noqa: E402
from soe import room as roommod  # noqa: E402

ROOT = Path(__file__).resolve().parents[2]
rom = Rom.load(ROOT / "Secret of Evermore (Europe).sfc") if hasattr(Rom, "load") else Rom(ROOT / "Secret of Evermore (Europe).sfc")
oracle = Path(sys.argv[1])
prefixes = sys.argv[2:]
cache = {}


def u16(b, o):
    return b[o] | b[o + 1] << 8


for d in sorted(p for p in oracle.iterdir() if (p / "state.json").exists()):
    if prefixes and not any(d.name.startswith(x) for x in prefixes):
        continue
    st = json.loads((d / "state.json").read_text())
    v = st["vars"]
    m = v["map"]
    if m in (0, 97):
        continue
    if m not in cache:
        r = roommod.read_room(rom, m)
        cache[m] = (r, roommod.characters(rom, r), roommod.palettes(rom, r))
    r, chars, pals = cache[m]
    vram = (d / "vram.bin").read_bytes()
    cg = (d / "cgram.bin").read_bytes()
    regs = st["ppu_regs"]
    # characters per slot
    bad_slots = []
    for slot in range(min(256, len(r.graphics))):
        c = roommod.slot_chr(slot)
        ok = all(vram[0x4000 + (c + q) * 32:0x4000 + (c + q) * 32 + 32] == chars[(c + q) * 32:(c + q) * 32 + 32]
                 for q in (0, 1, 16, 17))
        if not ok:
            bad_slots.append(slot)
    nslots = len(r.graphics)
    anim_slots = list(range(nslots - len(r.animation_graphics), nslots))
    # cgram rows
    rows = []
    for row in range(1, 8):
        if row - 1 < len(pals):
            same = sum(u16(cg, 2 * (16 * row + k)) == pals[row - 1][k] for k in range(16))
            rows.append(same)
    # tilemaps at camera
    cx, cy = v["cam_x"], v["cam_y"]
    hits = {"bg1": 0, "bg2": 0}
    total = 0
    for ty in range(cy >> 4, (cy + 223 >> 4) + 1):
        for tx in range(cx >> 4, (cx + 255 >> 4) + 1):
            if not (0 <= tx < r.width and 0 <= ty < r.height):
                continue
            total += 1
            s = r.stamp(r.grid[ty * r.width + tx])
            slot = ((ty & 31) << 5) | (tx & 31)
            if u16(vram, 2 * slot) == s[0]:
                hits["bg1"] += 1
            if u16(vram, 0x800 + 2 * slot) == s[1]:
                hits["bg2"] += 1
    print(f"{d.name}: map {m} {r.width}x{r.height} cam {cx},{cy} hofs {regs['hofs'][:2]} vofs {regs['vofs'][:2]} "
          f"bgsc {regs['bgsc']} nba {regs['bg12nba']} tm {regs['tm']} ts {regs['ts']} cgwsel {regs['cgwsel']} "
          f"cgadsub {regs['cgadsub']} hdr {r.header.hex()}")
    print(f"   chars: {len(bad_slots)} of {nslots} slots differ {bad_slots[:12]} (anim slots {anim_slots})")
    print(f"   cgram rows 1-7 same colours: {rows}; tilemap bg1 {hits['bg1']}/{total} bg2 {hits['bg2']}/{total}")
