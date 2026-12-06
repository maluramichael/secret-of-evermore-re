"""Fonts and the text window renderer of the Europe ROM.

Fonts (verified against the game's own font loader, see docs/text.md):

    font table   $8C:EAE7   two words: offsets of font 0 and font 1 in bank $C4
    font 0       $C4:0000   dialogue font
    font 1       $C4:0FA2   narrow font
    layout       [height][columns] header, then 160 glyphs of height*columns bytes (column by
                 column, one byte per row, 1bpp, bit 7 = left pixel), then 160 width bytes

The font loader is $8CA144 (height -> $0B3D, bytes per glyph -> $0B3F, glyph base -> $0B41,
width table -> $92). Glyph index = code - 0x20 for codes below 0xC0, code - 0x59 from 0xC0.

`TextWindow` reproduces how the game draws a text into a window ($8CA198 layout, $8CA761 glyph
dispatch, $8CA960 blitter): 2bpp tiles in a column-major buffer that the game copies to VRAM
unchanged (window tile base $1A), glyph pixels in color 1, a drop shadow one pixel right and one
down in color 2 (off with 0x8F), color 3 with flag 8, word wrap by measured width.

The older `extract` output (font_main.png / font_small.png, 8x8 sheets from fixed offsets) is kept
unchanged for the viewer; `extract` additionally writes font0.png / font1.png and fonts.json from
the real layout.
"""
from __future__ import annotations
import json
from dataclasses import dataclass, field
from pathlib import Path

from .rom import Rom

_COLS = 16          # glyphs per row in the sheet
_SCALE = 2          # upscale factor for viewable PNGs

FONT_BANK = 0x040000        # $C4:0000
FONT_TABLE = 0x0CEAE7       # $8C:EAE7
FONT_GLYPHS = 160
NAME_CHARS = 0x0CB9B9       # $8C:B9B9, character set of the name entry screen (72 codes, ends with 0)
TAB_STOPS = [16 * k + 15 for k in range(16)]   # $7E:2000 as $8CA17C fills it


@dataclass
class Font:
    height: int
    columns: int
    widths: list[int]
    rows: list[list[int]]       # per glyph: `height` 16-bit rows, bit 15 = left pixel


def read_font(data: bytes, index: int) -> Font:
    t = FONT_TABLE + 2 * index
    base = FONT_BANK + (data[t] | data[t + 1] << 8)
    height, columns = data[base], data[base + 1]
    per = height * columns
    glyphs = base + 2
    widths = list(data[glyphs + FONT_GLYPHS * per:glyphs + FONT_GLYPHS * per + FONT_GLYPHS])
    rows = []
    for g in range(FONT_GLYPHS):
        r = [0] * height
        for c in range(columns):
            for y in range(height):
                r[y] |= data[glyphs + g * per + c * height + y] << (8 - 8 * c)
        rows.append(r)
    return Font(height, columns, widths, rows)


def glyph_index(code: int) -> int:
    return code - 0x20 if code < 0xC0 else code - 0x59


def name_chars(data: bytes) -> bytes:
    """Character codes of the name entry grid, in grid order (18 per row on screen)."""
    end = data.index(0, NAME_CHARS)
    return data[NAME_CHARS:end]


@dataclass
class TextWindow:
    """One text window as the game keeps it at $7E:034D + n (fields named by their offset)."""
    width: int                  # $1C tiles
    height: int                 # $1E tiles
    margin: int = 0             # $0A left margin in pixels
    top: int = 0                # $0C first text row
    space: int = 4              # $04 space width
    spacing: int = 1            # $06 gap after each glyph
    line_gap: int = 1           # $08 extra rows between lines
    flags: int = 0              # $12: 1 no shadow, 2 bold, 4 inverted, 8 color 3, 0x10 center,
                                #      0x20 right, 0x40 slow, 0x400 no wrap
    x: int | None = None        # $00 cursor, default margin
    y: int | None = None        # $02 cursor, default top
    pattern: bytes = bytes(16)  # background tile, 16 bytes from $C4:<$26> (window prefs)
    buf: bytearray = field(default=None)  # type: ignore[assignment]

    def __post_init__(self):
        if self.buf is None:
            self.buf = bytearray(self.pattern * (self.width * self.height))
        if self.x is None:
            self.x = self.margin
        if self.y is None:
            self.y = self.top

    # --- blitter $8CA960 -------------------------------------------------------------------
    def _blit(self, font: Font, g: int, x: int, y: int):
        hp = self.height * 8
        width = font.widths[g]
        shift = x & 7
        col = x >> 3
        f = self.flags
        for c in range(font.columns):
            if c * 8 >= width and c > 0:
                break
            for r in range(font.height):
                byte = (font.rows[g][r] >> (8 - 8 * c)) & 0xFF
                v = (byte << (8 - shift)) & 0xFFFF          # high byte: this column, low: next
                sh = v >> 1
                for part, (gb, sb) in enumerate(((v >> 8, sh >> 8), (v & 0xFF, sh & 0xFF))):
                    tc = col + c + part
                    if tc >= self.width:
                        continue
                    o = tc * hp * 2 + (y + r) * 2
                    if o + 3 >= len(self.buf) + 2:
                        continue
                    b = self.buf
                    if f & 4:   # inverted ($8CAAA6): glyph color 2, shadow color 1
                        if not f & 1 and o + 3 < len(b):
                            b[o + 3] &= ~sb & 0xFF
                            b[o + 2] |= sb
                        b[o] &= ~gb & 0xFF
                        b[o + 1] |= gb
                        continue
                    if not f & 1 and o + 3 < len(b):
                        b[o + 2] &= ~sb & 0xFF
                        b[o + 3] |= sb
                    if f & 8:
                        b[o + 1] |= gb
                        b[o] |= gb
                    else:
                        b[o + 1] &= ~gb & 0xFF
                        b[o] |= gb

    # --- glyph dispatch $8CA761 / $8CA8BC ----------------------------------------------------
    def _draw(self, font: Font, c: int):
        if c == 0:
            return
        if 0x84 <= c < 0xC0:
            if c == 0x8A:
                self.x += font.widths[0x60] + self.spacing
            elif c == 0x8B:
                self.x += font.widths[0x61] + self.spacing
            elif c == 0x8E:
                self.flags &= ~1
            elif c == 0x8F:
                self.flags |= 1
            elif c == 0x90:
                self.flags |= 2
            elif c == 0x91:
                self.flags &= ~2
            elif c == 0x96:
                self.flags |= 0x40
            elif c == 0x97:
                self.flags &= ~0x40
            elif c == 0x98:
                self.flags |= 4
            elif c == 0x99:
                self.flags &= ~4
            return
        if c >= 0xC0:
            c -= 0x39
        if c == 0x0A:
            # $8CA8BC: LDA $0B3D / CLC / ADC gap / ADC y without a CLC in between, so the carry of the first add
            # counts (gap -1 moves y by 12, not 11; the load menu relies on it)
            first = font.height + (self.line_gap & 0xFFFF)
            self.x = self.margin
            self.y = (self.y + first + (first >> 16)) & 0xFFFF
        elif c == 0x09:
            self.x = _tab(self.x - self.margin) + self.margin
        elif c == 0x20:
            self.x += self.space
        else:
            g = c - 0x20
            remaining = self.width * 8 - self.margin - self.x
            w = font.widths[g]
            if w < remaining:
                if self.flags & 2:
                    self._blit(font, g, self.x, self.y)
                    self._blit(font, g, self.x + 1, self.y)
                    w += 1
                else:
                    self._blit(font, g, self.x, self.y)
            self.x += w + self.spacing

    # --- layout $8CA198 ----------------------------------------------------------------------
    def clear(self):
        """$8CB2F2: every tile becomes the background pattern, cursor back to margin/top."""
        self.buf[:] = self.pattern * (self.width * self.height)
        self.x = self.margin
        self.y = self.top

    def layout(self, font: Font, raw: bytes, names: dict[int, bytes] | None = None):
        """Generator: lay out and draw `raw` (expanded text bytes) like $8CA198. Yields where the
        game waits for the player: "wait85" (code 0x85, text goes on in the same box), "page86"
        (0x86, the box is cleared after the press), "full" (box full, cleared after the press);
        and "clear87" (0x87, cleared without waiting). Ends after the last line ("end").
        names: text for 0x81/0x82 (boy, dog) and 0xA1-0xA8 (values)."""
        names = names or {}
        stack: list[tuple[bytes, int]] = []
        src, pos = bytes(raw), 0
        line_w = self.width * 8 - 2 * self.margin                       # $0E
        self.flags &= ~0x80

        def at(i):
            return src[i] if i < len(src) else 0

        def used():
            return 0 if self.flags & 0x30 else self.x - self.margin

        line: list[int] = []
        lu = used()                                                     # $0C
        pending = 0                     # $02: space before the next word, reset only per line
        while True:
            # measure the next word ($8CA1D9)
            word = 0
            i = pos
            while True:
                c = at(i)
                i += 1
                if c == 0 or c == 0x0A:
                    break
                if 0x80 <= c < 0xC0:
                    if c == 0x80:
                        i += 2
                        continue
                    if c == 0x8A:
                        word += font.widths[0x60] + self.spacing + (1 if self.flags & 2 else 0)
                        continue
                    if c == 0x8B:
                        word += font.widths[0x61] + self.spacing
                        continue
                    break
                if c == 0x20:
                    pending += self.space + self.spacing
                    break
                if c == 0x09:
                    pending += _tab(lu) - lu
                    break
                word += pending
                pending = 0
                word += font.widths[glyph_index(c)] + self.spacing
            total = word + lu
            wrap = False
            if total <= line_w:
                lu = total
            elif self.flags & 0x400:
                lu = self.flags                                         # the game stores A here
            elif word >= line_w:
                lu = word
            else:
                wrap = True
            if not wrap:
                # copy the word into the line buffer ($8CA313)
                stop = False
                while True:
                    c = at(pos)
                    pos += 1
                    if 0x80 <= c < 0xC0:
                        if c == 0x80:
                            line += [0x80, at(pos), at(pos + 1)]
                            pos += 2
                            continue
                        if c in (0x81, 0x82, 0x83, 0x84) or 0xA1 <= c <= 0xA8:
                            stack.append((src, pos))
                            text = {0x83: b"player 3", 0x84: b"player 4"}.get(c, names.get(c, b""))
                            src, pos = text + b"\x00", 0
                            break                                       # measure from the name
                        if c in (0x86, 0x87):
                            line.append(c)
                            stop = True
                            break
                        if c in (0x92, 0x93, 0x94):
                            self.flags = {0x92: (self.flags & ~0x20) | 0x10,
                                          0x93: self.flags & ~0x30,
                                          0x94: (self.flags & ~0x10) | 0x20}[c]
                            break
                        if c in (0x96, 0x97):
                            line.append(c)
                            break
                        if c in (0x88, 0x89, 0x95):
                            raise ValueError(f"control 0x{c:02X} loops forever in the game")
                        line.append(c)
                        continue
                    if c == 0x0A:
                        stop = True
                        break
                    if c == 0:
                        if stack:
                            src, pos = stack.pop()
                            break
                        self.flags |= 0x80
                        stop = True
                        break
                    line.append(c)
                    if c == 0x20:
                        break
                if not stop:
                    continue
            # render the line ($8CA529)
            if self.flags & 0x10:
                self.x = (line_w - lu) >> 1
            elif self.flags & 0x20:
                self.x = self.width * 8 - lu - self.margin
            restart = False
            k = 0
            while k < len(line):
                c = line[k]
                k += 1
                if c == 0x80:
                    k += 2
                elif c == 0x85:
                    yield "wait85"
                elif c == 0x86:
                    yield "page86"
                    self.clear()
                    restart = True
                    break
                elif c == 0x87:
                    yield "clear87"
                    self.clear()
                    restart = True
                    break
                else:
                    self._draw(font, c)
            line = []
            if not restart:
                if self.flags & 0x80:
                    yield "end"
                    return
                self.x = self.margin
                self.y += font.height + self.line_gap
                if self.height * 8 - font.height < self.y:
                    self.y = self.top
                    yield "full"
                    self.clear()
            lu = used()
            pending = 0

    def draw_grid(self, font: Font, codes: bytes, cols: int):
        """$8CBE83: one glyph per cell, centered in cells of line width / cols pixels, rows
        (height - top) / 4 pixels apart (the name entry grid, `name_chars`). Draws with the blitter
        directly, so no spacing, bold or control codes."""
        line_w = self.width * 8 - 2 * self.margin                       # $0E
        cell_w = line_w // cols                                         # $32
        cell_h = (self.height * 8 - self.top) // 4                      # $34
        self.x = cell_w // 2 + self.margin
        self.y = self.top
        for c in codes:
            if c == 0:
                break
            if c >= 0xC0:
                c -= 0x39
            half = font.widths[c - 0x20] >> 1
            if self.x + half - self.margin >= line_w:
                self.x = cell_w // 2 + self.margin
                self.y += cell_h
            self._blit(font, c - 0x20, self.x - half, self.y)
            self.x += cell_w

    def draw_text(self, font: Font, raw: bytes, names: dict[int, bytes] | None = None, stops: int = 1) -> str:
        """Run the layout up to the `stops`-th stop (see `layout`) and return its name."""
        what = "end"
        for n, what in enumerate(self.layout(font, raw, names), 1):
            if n >= stops:
                break
        return what

    def tiles(self) -> bytes:
        """The window's tiles in VRAM order (column-major, 16 bytes per 2bpp tile)."""
        return bytes(self.buf)


def _tab(x: int) -> int:
    for t in TAB_STOPS:
        if t >= x + 1:
            return t
    return TAB_STOPS[-1]


def _render_sheet(rom: Rom, key: str):
    from PIL import Image
    start, end = rom.span(key)
    n_tiles = (end - start) // 8
    rows = (n_tiles + _COLS - 1) // _COLS
    img = Image.new("RGBA", (_COLS * 8, rows * 8), (0, 0, 0, 0))
    px = img.load()
    for t in range(n_tiles):
        tile = rom.decode_1bpp(rom.read(start + t * 8, 8))
        ox, oy = (t % _COLS) * 8, (t // _COLS) * 8
        for y in range(8):
            for x in range(8):
                if tile[y][x]:
                    px[ox + x, oy + y] = (255, 255, 255, 255)
    if _SCALE != 1:
        img = img.resize((img.width * _SCALE, img.height * _SCALE), Image.NEAREST)
    return img, n_tiles


def _font_sheet(font: Font):
    from PIL import Image
    cell = 8 * font.columns + 2
    rows = (FONT_GLYPHS + _COLS - 1) // _COLS
    img = Image.new("RGBA", (_COLS * cell, rows * (font.height + 2)), (0, 0, 0, 0))
    px = img.load()
    for g in range(FONT_GLYPHS):
        ox, oy = (g % _COLS) * cell, (g // _COLS) * (font.height + 2)
        for y in range(font.height):
            for x in range(8 * font.columns):
                if font.rows[g][y] >> (15 - x) & 1:
                    px[ox + x, oy + y] = (255, 255, 255, 255)
    return img.resize((img.width * _SCALE, img.height * _SCALE), Image.NEAREST)


def extract(rom: Rom, out: Path) -> dict:
    out.mkdir(parents=True, exist_ok=True)
    summary = {}
    for key, fname in (("font_main", "font_main.png"), ("font_small", "font_small.png")):
        img, n = _render_sheet(rom, key)
        img.save(out / fname)
        summary[key] = n
    meta = {}
    for i in range(2):
        f = read_font(rom.data, i)
        _font_sheet(f).save(out / f"font{i}.png")
        meta[f"font{i}"] = {"height": f.height, "columns": f.columns, "widths": f.widths}
    meta["name_chars"] = name_chars(rom.data).hex()
    (out / "fonts.json").write_text(json.dumps(meta, indent=1))
    summary["fonts"] = 2
    return summary
