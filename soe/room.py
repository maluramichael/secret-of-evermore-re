"""Decode a room (map) of the Europe ROM completely from the ROM, without the emulator.

Format: the room blob as documented for the US ROM by r-bin/everscript-vscode
(docs/map-format/room-reference.md, MIT), checked here against the Europe ROM and
against Mesen2 dumps of the game's own map loader (docs/maps.md):

    +0x00  header                    13 bytes
    +0x0D  step-on triggers          [len:2] len/6 x 6
           B triggers                [len:2] len/6 x 6
           palette families          [n:1]  n x family:2   (BG palettes 1-7 = the first seven)
           palette-cycle descriptors [n:1]  n x 3
           Block 1  graphics list    [len:2][sub:1][size:2] data   16-bit deltas, prefix sum = graphic ids
           Section 2 animated tiles  [n:1][len:2] descriptors, 0xFF, frames
           Section 3 objects         [n:1]  n x offset:2
           Block 2  grid             [len:2][0x07][w*h*2] 2D word codec (opcode 7)
           Section 4 cuttable grass  [len:2] data
           Block 3  stamps           [len:2][sub:1][size:2] data   three planar slices: BG1, BG2, collision

Europe addresses (found through the same reader code as in the US ROM):
    tile graphics pointer table  $EF0000 (US $EE0000), 3 bytes per graphic, 6708 entries
    BG palette families          $9D:C323 + 32 * family (US $9C:C322), loader at $90D070
"""
from __future__ import annotations

from dataclasses import dataclass, field

from soe import maps
from soe.lz import decompress as decompress_tile
from soe.mapbake import _Op7, decompress_lzss

TILE_TABLE = 0x2F0000      # $EF0000
TILE_COUNT = 6708
PALETTE_BASE = 0x1DC323    # $9D:C323
CHAR_BASE = 0x4000         # VRAM byte address of the BG1/BG2 characters


def _u16(d: bytes, o: int) -> int:
    return d[o] | d[o + 1] << 8


def _block(d: bytes, p: int) -> tuple[bytes, int]:
    """[len:2][sub:1][size:2] data with sub 0 (raw) or 3 (LZSS). Returns (data, offset after the block)."""
    ln = _u16(d, p)
    sub = d[p + 2]
    size = _u16(d, p + 3)
    if sub == 0x03:
        out, _ = decompress_lzss(d, p + 2)
    elif sub == 0x00:
        out = bytes(d[p + 5:p + 5 + size])
    else:
        raise ValueError(f"unknown block sub-flag 0x{sub:02X} at 0x{p:06X}")
    return out[:size], p + 2 + ln


@dataclass
class Room:
    index: int
    offset: int
    header: bytes
    width: int
    height: int
    families: list[int]
    graphics: list[int]                 # graphic ids in slot order (Block 1, then animation frame 0)
    animation_graphics: list[int]
    grid: list[int]                     # w*h stamp ids (WRAM offsets in bank $7F)
    stamps: list[tuple[int, int, int]]  # (BG1 word, BG2 word, collision word)
    offsets: dict = field(default_factory=dict)

    def stamp(self, cell_id: int) -> tuple[int, int, int]:
        return self.stamps[(cell_id - self.width * self.height * 2) // 8]


def read_room(rom, index: int) -> Room:
    d = rom.data
    base = maps.map_offset(rom, index)
    p = base
    header = bytes(d[p:p + 13])
    w, h = header[2], header[3]
    p += 13
    offs = {}
    for name in ("step_triggers", "b_triggers"):
        offs[name] = p
        p += 2 + _u16(d, p)
    offs["families"] = p
    n = d[p]
    families = [_u16(d, p + 1 + 2 * k) for k in range(n)]
    p += 1 + 2 * n
    offs["palette_cycles"] = p
    p += 1 + 3 * d[p]
    offs["block1"] = p
    raw, p = _block(d, p)
    graphics, acc = [], 0
    for k in range(0, len(raw) - 1, 2):
        acc = (acc + _u16(raw, k)) & 0xFFFF
        graphics.append(acc)
    offs["animation"] = p
    count, ln = d[p], _u16(d, p + 1)
    table = p + 3
    anim = []
    for c in range(count):
        frames_off = _u16(d, table + 4 * c + 2)
        anim.append(_u16(d, table + frames_off + 1))   # frame 0: [ticks:1][graphic:2]
    p = table + ln
    offs["objects"] = p
    p += 1 + 2 * d[p]
    offs["block2"] = p
    ln2 = _u16(d, p)
    if d[p + 2] != 0x07:
        raise ValueError(f"room {index}: Block 2 is not opcode 7 at 0x{p:06X}")
    faa = w * h * 2
    # The grid codec starts its new-stamp counter at the number of cuttable-grass sources ($0FC4), the first
    # byte of Section 4, which follows Block 2 (r-bin markov.ts `fc4`). Rooms without grass start at 0.
    cut = p + 2 + ln2
    fc4 = d[cut + 2] if _u16(d, cut) else 0
    grid = _Op7(d, p + 2, faa, faa << 3, fc4, w * 2).run()
    p = cut
    offs["cuttable"] = p
    p += 2 + _u16(d, p)
    offs["block3"] = p
    planar, p = _block(d, p)
    n3 = len(planar) // 6
    stamps = [(_u16(planar, 2 * k), _u16(planar, 2 * (n3 + k)), _u16(planar, 2 * (2 * n3 + k))) for k in range(n3)]
    offs["object_area"] = p
    return Room(index, base, header, w, h, families, graphics + anim, anim, grid, stamps, offs)


def tile_offset(rom, graphic: int) -> int:
    o = TILE_TABLE + 3 * graphic
    return (rom.data[o] | rom.data[o + 1] << 8 | rom.data[o + 2] << 16) & 0x3FFFFF


def slot_chr(slot: int) -> int:
    """CHR index of the top-left 8x8 tile of a graphics slot (room-reference.md section 5)."""
    return (slot // 8) * 0x20 + (slot % 8) * 2


def characters(rom, room: Room) -> bytearray:
    """BG characters as the loader leaves them in VRAM from CHAR_BASE (0x8000 bytes, 1024 8x8 tiles)."""
    vram = bytearray(0x8000)
    for slot, g in enumerate(room.graphics[:256]):
        block, _ = decompress_tile(rom.data, tile_offset(rom, g))
        c = slot_chr(slot)
        for q, dc in enumerate((0, 1, 16, 17)):
            o = (c + dc) * 32
            if o + 32 <= len(vram):
                vram[o:o + 32] = block[32 * q:32 * q + 32]
    return vram


def palettes(rom, room: Room) -> list[list[int]]:
    """CGRAM rows 1-7 (BGR555 words) from the first seven families."""
    rows = []
    for fam in room.families[:7]:
        o = PALETTE_BASE + 32 * fam
        rows.append([_u16(rom.data, o + 2 * k) for k in range(16)])
    return rows


def bgr555(v: int) -> tuple[int, int, int]:
    r, g, b = v & 31, (v >> 5) & 31, (v >> 10) & 31
    return (r << 3 | r >> 2, g << 3 | g >> 2, b << 3 | b >> 2)


def render(rom, room: Room, *, layers=("bg2", "bg1")):
    """Whole room as an RGB image: BG2 (terrain), then BG1 (canopy) over it, colour 0 transparent."""
    from PIL import Image
    vram = characters(rom, room)
    pal = [[(0, 0, 0)] * 16] + [[bgr555(c) for c in row] for row in palettes(rom, room)]
    while len(pal) < 8:
        pal.append([(255, 0, 255)] * 16)
    img = Image.new("RGB", (room.width * 16, room.height * 16), (0, 0, 0))
    px = img.load()

    def draw(word: int, cx: int, cy: int) -> None:
        chr0, row = word & 0x3FF, (word >> 10) & 7
        hf, vf = word & 0x4000, word & 0x8000
        for ty in range(2):
            for tx in range(2):
                c = chr0 + (tx ^ (1 if hf else 0)) + 16 * (ty ^ (1 if vf else 0))
                o = c * 32
                if o + 32 > len(vram):
                    continue
                for y in range(8):
                    p0, p1, p2, p3 = vram[o + 2 * y], vram[o + 2 * y + 1], vram[o + 16 + 2 * y], vram[o + 17 + 2 * y]
                    for x in range(8):
                        bit = 7 - x
                        v = ((p0 >> bit) & 1) | ((p1 >> bit) & 1) << 1 | ((p2 >> bit) & 1) << 2 | ((p3 >> bit) & 1) << 3
                        if not v:
                            continue
                        sx = x if not hf else 7 - x
                        sy = y if not vf else 7 - y
                        px[cx + tx * 8 + sx, cy + ty * 8 + sy] = pal[row][v]

    for i, cell in enumerate(room.grid):
        cx, cy = (i % room.width) * 16, (i // room.width) * 16
        bg1, bg2, _ = room.stamp(cell)
        if "bg2" in layers:
            draw(bg2, cx, cy)
        if "bg1" in layers:
            draw(bg1, cx, cy)
    return img
