# Text: fonts, story text, text windows, name tables

File offsets are for the Europe ROM (SHA1 `ae17166919fdfdf26cc5771f83cfd19eaf71806c`) unless
marked US. SNES addresses are HiROM (`$C4:0000` = file `0x040000`, `$92:8000` = file
`0x128000`). Every address below was found at the code that uses it, and the results were
checked against the running game (Mesen2 dumps, see "Verification").

Code: `soe/dialogue.py` (story text), `soe/fonts.py` (fonts, text window renderer),
`soe/text.py` (plain strings, name tables, map names). Tools: `tools/text_dump.py`,
`tools/text_probe.py` + `tools/mesen/text_probe.lua`, `tools/text_probe_verify.py`,
`tools/text_window_check.py`, `tools/text_disasm.py`.

## How the Europe addresses were found

The Europe text engine is not the US one moved. The approach that worked: find the US routine
that reads a known US table, then search the Europe ROM for the same instruction bytes with the
operands masked.

- US `$8CCCF5` turns a text id into a pointer: `STA $26 / LDA #$0091 / STA $28 / LDY #$D000 /
  LDA [$26],Y / AND #$7FFF / STA $22 / INY / LDA [$26],Y / ASL ...`.
- Europe has the same bytes at `$8CD0B8` and `$8CD0F6`, with `LDA #$0092 / LDY #$8000`.
- Next to it, the Europe decompressor (`$8CD147`) is a different algorithm. None of the US codec
  tables (digrams, character table, dictionaries) exists in the Europe ROM, not even as an 8-byte
  run. This is why every earlier attempt to find "the Europe tables" failed, including the
  rejection of the table at `0x128000`, which is in fact the right pointer table.

`tools/text_disasm.py` is the small 65816 disassembler used for this.

## Fonts

| | Address | Notes |
|---|---|---|
| font table | `$8C:EAE7` | two words: offsets of font 0 and font 1 in bank `$C4` |
| font 0 | `$C4:0000` (`0x040000`) | dialogue font |
| font 1 | `$C4:0FA2` (`0x040FA2`) | narrow font (credits titles) |
| loader | `$8CA144` | X = font offset |

Layout of a font: `[height][columns]`, then 160 glyphs of `height * columns` bytes, then 160
width bytes. A glyph is stored column by column: `height` bytes for the left 8 pixels, then
`height` bytes for the next 8; 1bpp, bit 7 is the left pixel. Both fonts are 12 rows high and 2
columns wide. The loader stores height in `$0B3D`, bytes per glyph in `$0B3F`, the glyph base in
`$0B41` and the width table address in `$92` (bank `$C4` in `$94`).

The earlier "main font at 0x40003, small font at 0x40C84, 8x8" reading was an artefact: the
data are 12-row glyphs, and the 2-byte header makes 8x8 tiles line up only at an odd offset.
`font_main.png` / `font_small.png` keep that old reading for the viewer; `font0.png`,
`font1.png` and `fonts.json` are the real fonts.

Character codes and glyphs (font 0):

| Code | Glyph |
|---|---|
| `0x20` | space (width from the window, not from the font) |
| `0x21-0x7F` | glyph `code - 0x20`: ASCII, except `0x5E` →, `0x5F` …, `0x60` ‘, `0x7B` “, `0x7D` ”, `0x7E` OK, `0x7F` ← |
| `0x80-0xBF` | control codes (below) |
| `0xC0-0xF3` | glyph `code - 0x59`: `¡ ¿ ª º « » ß ☺ À Á Â Ä È É Ê Ë Ì Í Î Ï Ç ç Ñ ñ Ò Ó Ô Ö Ù Ú Û Ü à á â ä è é ê ë ì í î ï ò ó ô ö ù ú û ü` |
| glyphs `0x60`, `0x61` | the two choice pointers (only their widths are used, for `0x8A`/`0x8B`) |

Font 1 has the same order, with small differences (`■` instead of →, `í ï î` swapped).

## Story text

| | Address | Notes |
|---|---|---|
| pointer table | `$92:8000` (`0x128000`) | 3080 entries of 3 bytes; ends at the follower table |
| follower table | `$92:A418` (`0x12A418`) | 256 x 14 bytes |
| id -> pointer | `$8CD0B8`, `$8CD0F6` | A = byte offset into the table (script operand) |
| decompressor | `$8CD147` | output to `$7F:D81E` (`$8CD0B8`) or a ring of `0x50`-byte slots at `$7F:DC1E` |

Event scripts give the text as a byte offset into the pointer table, so text id = word / 3.

Pointer entry `[b0 b1 b2]`: `addr = (b0 | b1 << 8) & 0x7FFF`,
`bank = 0xC0 + ((b2 << 1 | b1 >> 7) & 0xFF)`, file offset `(bank & 0x3F) << 16 | addr`;
`b2 & 0x80` set means compressed. 72 of the 3080 entries are stored uncompressed and read in place
up to `0x00`.

### Decompressor `$8CD147`

An order-1 context model with 4-bit codes. `prev` is the last byte written, it starts at 0. Input
is read as nibbles, low nibble of each byte first, then the high nibble.

| Nibble | Output |
|---|---|
| 1-13 | `follow[14 * prev + nibble]` |
| 14 | `follow[14 * prev + 0]` |
| 15 | `follow[14 * prev + 0]` twice (the second with the new `prev`) |
| 0 after a high nibble | the next whole input byte (stops if it is 0) |
| 0 after a low nibble | high nibble of this byte, low nibble of the next byte as the high half; decoding goes on with the high nibble of that next byte (not checked for 0) |

Decoding stops after a 0 from the follower table or from a byte-aligned literal. A split literal
0 is written without stopping, so the buffer can hold `00` followed by more bytes; the renderer
stops at the first 0 anyway. `EuropeText.raw` returns exactly the bytes the game writes.

All 3080 texts decode to clean text with no unknown byte; `tools/text_dump.py` writes them to
`assets/text/dialogue_eu.txt` (6 entries are empty).

### Control codes

From the two passes of the renderer: layout `$8CA198` (jump table `$8C:A339`), line output
`$8CA529` (table `$8C:A57D`) and glyph dispatch `$8CA761` (table `$8C:A785`).

| Code | Meaning | Readable form |
|---|---|---|
| `00` | end of text | `{END}` |
| `09` | tab: next stop from `$7E:2000` (15, 31, 47, ...) | `{TAB}` |
| `0A` | line break | `{BR}` |
| `80 nn tt` | pause of `((tt << 8 \| nn) >> 1) & 0x3FFF` frames, a button ends it; `tt` is `80` in 2028 pauses, `81`/`82` in 83 (73 texts) | `{PAUSE:nn}`, `{PAUSE:nn:tt}` |
| `81` / `82` | boy's / dog's name (`$7E:2210` / `$7E:2234`) | `{NAME:Boy}` / `{NAME:Dog}` |
| `83` / `84` | the literal strings `player 3` / `player 4` (`$8C:A431` / `$8C:A459`) | `{NAME:Player3}` ... |
| `85` | wait for a button, then go on in the same box (`$8CA605`) | `{WAIT}` |
| `86` | wait for a button, then clear the box (`$8CA66A`) | `{PAGE}` |
| `87` | clear the box without waiting (`$8CA6B5`) | `{CLEAR}` |
| `8A` / `8B` | choice option: reserves the width of glyph `0x60` / `0x61`, records the position at `$061F` | `{CHOICE2}` / `{CHOICE}` |
| `8E` / `8F` | shadow on / off (window flag 1) | `{SHADOW}` / `{NOSHADOW}` |
| `90` / `91` | bold on / off (flag 2: glyph drawn twice, 1 pixel apart, one pixel wider) | `{BOLD}` / `{UNBOLD}` |
| `92` / `93` / `94` | center / left / right for the following lines (flags 0x10 / 0x20) | `{CENTER}` / `{LEFT}` / `{RIGHT}` |
| `96` / `97` | slow typing on / off (flag 0x40: one frame per two glyphs) | `{SLOW}` / `{FAST}` |
| `98` / `99` | inverted on / off (flag 4: glyph color 2, shadow color 1) | `{INVERT}` / `{UNINVERT}` |
| `A1-A8` | insert value n from the table at `$7E:2535` (formatted by `$80B37A`/`$80B21F`) | `{VALUE:n}` |
| `88` `89` `95` | jump back to the word measurement without advancing; would hang, never used | |

The byte values agree with the r-bin/everscript compiler (MIT, github.com/r-bin/everscript,
written for the US ROM): BOY, DOG, P3, P4, LF, END, PAUSE (`80 xx 80`), PAGE (`87`), CHOICE
(`8B`), CHOICE_RIGHT (`8A`), BOLD/UNBOLD, CENTER/LEFT/RIGHT, SLOW (`96`), UNSLOW (`97`),
INVERTED (`98`). The names in this repo describe what the Europe handlers do.

## Text windows

Text is drawn into windows. The game keeps one structure per window at `$7E:034D` and following
(`$034D`, `$0379`, `$03A5`, `$03DD`, `$0409`, `$0435`, `$046D`, `$0499`; init `$8CAED7`) and a tile
buffer in WRAM (`$7F:A000`, `A500`, `AA00`, `AF00`, `B400`, `B900`, `BE00`, `C300`).

| Offset | Field |
|---|---|
| `$00`, `$02` | cursor x, y in pixels |
| `$04` | space width (4) |
| `$06` | gap after each glyph (1) |
| `$08` | extra rows between lines |
| `$0A` | left margin |
| `$0C` | first text row (cursor y after a clear) |
| `$0E` | line width = width * 8 - 2 * margin |
| `$10` | nesting depth (names, values) |
| `$12` | flags: 1 no shadow, 2 bold, 4 inverted, 8 color 3, 0x10 center, 0x20 right, 0x40 slow, 0x80 text done, 0x400 no wrap |
| `$14`, `$16` | tilemap row, column of the top left tile |
| `$18` | tile buffer address (bank `$7F`) |
| `$1A` | VRAM word address of the first tile |
| `$1C`, `$1E` | width, height in tiles |
| `$20` | height in pixels |
| `$26` | background tile: 16 bytes at `$C4:<$26>` (`$1F64` = 16 zero bytes, empty; further 16-byte patterns follow; `$C4:1F44-1F63` before it look like BGR555 colors, not tiles) |
| `$28` | extra bits for the tilemap entries |
| `$2C`, `$2E` | name grid: rows, columns |

Tiles are 2bpp and column-major: all rows of the first tile column, then the next column. The
buffer is copied to VRAM unchanged, so tile `n` of the window is buffer bytes `16n..16n+15`.
Tilemap entries (`$8CB0A0`): `(($1A >> 3) | 0x2000 | $28) + column * height + row` at map row
`$14 + row`, column `$16 + column`, in the 32x32 map at VRAM word `$0800` (mirror `$7F:C800`).
Border (`$8CBA0E`, drawn by the caller where wanted): `0BF0` top left, `0BF1` top, `0BF2` top
right, `0BF3` left, `0BF4` right, `0BF5` bottom left, `0BF6` bottom, `0BF7` bottom right (tiles
`$3F0-$3F7`, palette 2). The blinking next arrow is a map entry at row `$14 + $1E`, column
`$16 + $1C - 2` (`$8CB922` / `$8CB96B` write `27E8` / `E572`).

Clearing (`$8CB2F2`) fills every tile with the background tile and puts the cursor at margin, top.

Graphics and colors the windows need (found by searching the ROM for the bytes in the name entry
dump; the code that loads them is not traced): border tiles `$3F0-$3F7` = 128 bytes at
`$C4:2534` (file `0x042534`); CGRAM 0-3 (text: 0, `6739`, 0, `5C00`) = 8 bytes at `$C4:24E4`,
CGRAM 8-11 (border palette 2) = 8 bytes at `$C4:252C`. Other window styles (Window Prefs) are
probably neighbouring blocks.

### Layout `$8CA198`

1. Measure the next word: sum of `width + gap` per glyph, plus the space before the word. The
   space width (`$04 + $06`) is carried from the end of the previous word into the next one, and
   reset only at the start of a line. Spaces are measured with `$04 + $06` but drawn with `$04`.
2. If the word does not fit (`used + word > $0E`), and the word alone fits a line, and flag 0x400
   is clear, the current line is output and the word goes to the next line. (With flag 0x400 the
   game stores the flags value as the used width; a quirk the port keeps.)
3. Otherwise the word, with its trailing space, is copied to the line buffer `$05B1`. `0A`, `00`,
   `86`, `87` end the line; `81`-`84` and `A1`-`A8` push the current pointer and continue from the
   name.
4. Output the line: center sets x = (`$0E` - used) / 2, right sets x = width * 8 - used - margin.
   Each glyph is drawn only if its width is less than the space left.
5. Next line: x = margin, y += font height + `$08`. If `height * 8 - font height < y`, the box is
   full: wait for a button, clear, go on.

A direct call of `$8CA761` with `0A` (not through the layout, used by the load menu) goes to `$8CA8BC`:
x = margin, `LDA $0B3D / CLC / ADC $08 / ADC $02`. There is no CLC before the second add, so with a negative
line gap the carry of the first add counts: gap -1 moves y by 12, not 11. `$0B3D` is the font height (byte 0
of the font header, stored by `$8CA144`).

### Glyph blitter `$8CA960`

For each glyph column and each row: `v = byte << (8 - (x & 7))` (16 bits: high byte into the tile
column of x, low byte into the next). Shadow `s = v >> 1`, written one row lower. Normal: shadow
sets bitplane 1 and clears bitplane 0 (color 2), then the glyph sets bitplane 0 and clears
bitplane 1 (color 1). Flag 8: glyph sets both (color 3). Flag 4 (inverted): shadow color 1, glyph
color 2. The second glyph column is drawn only if the glyph is wider than 8.

### Name entry grid `$8CBE83`

Character set `$8C:B9B9` (72 codes, 0-terminated): `A-Z 0-9 a-z , . ! ' - & #`, space, `7F`
(delete) and `7E` (OK); 18 per row. Cells are `$0E / columns` wide and
`(height px - top) / 4` high; each glyph is centered in its cell (x - width / 2) and drawn with the
blitter directly.

### Windows seen in the game

| Screen | Window | Map row, col | Tiles | VRAM word | Margin | Top | Line gap | Flags | Border | Text |
|---|---|---|---|---|---|---|---|---|---|---|
| name entry | `$034D` | 1, 2 | 20x3 | `$0C00` | 0 | 7 | 1 | 0 | no | `$C5:2065` |
| name entry | `$0379` | 5, 2 | 13x2 | `$0E80` | 0 | 2 | 1 | 0 | yes | the name |
| name entry | `$03A5` | 9, 2 | 28x8 | `$1100` | 0 | 4 | 1 | 0 | yes | grid, 18 columns |
| name entry | `$0435` | 19, 2 | 28x6 | `$1880` | 0 | 4 | 1 | 0 | yes | `$C5:207A` |
| load menu | `$034D` | 2, 2 | 28x2 | `$0C00` | 0 | 3 | 0 | 0x10 | yes | `$C5:21F7` "New Game" |
| load menu | `$0379`, `$03A5`, `$03DD`, `$0409` | 7 / 12 / 17 / 22, 2 | 28x3 | `$0EA0`, `$1140`, `$13E0`, `$1680` | 0 | 0 | -1 | 0 | yes | slot 0-3 |
| intro credits | `$034D` | 4, 4 | 24x20 | `$0C00` | 4 | 4 | 0 | 0 | no | 418-421 (titles font 1) |
| intro "Podunk, U.S.A." | `$034D` | 10, 4 | 24x6 | `$0C00` | 4 | 4 | 0 | 0x10 | no | 494, 495 |
| intro subtitles | `$034D` | 21, 6 | 20x6 / 22x7 | `$0C00` | 4 | 4 | 0 | 0 | no | 498-505 |
| intro subtitles | `$034D` | 13 or 20, 6 | 20x7 | `$0C00` | 4 | 4 | 0 | 0 | no | 523-525 |

Space 4 and gap 1 everywhere. The name entry text is on BG2 in mode 4, the intro text on BG3 in
mode 1; both use the map at word `$0800` and palette 0.

### Name entry and load menu screens

Both screens are built on `$808CAD`: font 0 (`$8CA144`, X = 0), window system `$8CAED7` (tiles `$3FE`/`$3FF`,
text colors `$C4:24E4`, window pattern 0 at word `$0B80`), menu screen `$8CBB0A` (mode 4, BG1 8bpp background
`$C4:25B4`/`$C4:3634` with colors `$C4:35B4` at 32, border tiles `$C4:2534` at word `$1F80`, border colors
`$C4:252C` at 8). Borders go into the tilemap mirror `$7F:C800` (`$8CBA0E`, entries `$0BF0 + part`), which
`$8CB397` uploads (0x700 bytes, map rows 0-27).

- Name entry (`$8D8000`, input `$8D824F` / `$8CBBE4`): see the four windows above. Key repeat `$808838`: a new
  press acts at once, a held one after 15 frames, then every 5. Left/right step through the 72 cells with wrap,
  up/down by 18. B enters the character under the cursor (`7F` deletes, `7E` finishes), Y deletes, START
  finishes. Sounds (`$8C8662`): `03` move, `40` character, `3F` delete, `12` finish. Finishing with an empty name
  flashes the screen (`$8CBF53`, mosaic `$2106` = `1F 2F 3F 4F 5F 4F 3F 2F 1F 00`, one step per frame) and
  goes on. A character is only added while its glyph still fits the line of the 13x2 window (`$8CBD6E`), so
  the maximum length depends on the glyph widths (16 in the test: "G" and 15 "f").
  Cursors are sprites: metasprites `$CD:335A` (grid, four 8x8 parts) and `$CD:3353` (name, one 16x16 part,
  blinking 16 frames on, 16 off), OBJ palette `$90:A8D2` at color `$B1`. At the title only the boy is named
  (default `$C5:0711`, empty), then the intro starts. The dog is named later by an event script (script command
  at `$8CE5A2`, default `$C5:0712`, empty; `$C5:0713` "The Dog" is the title's default for `$7E:2234`).
- Load menu (`$8DC6B1`, loop `$8DCA9D`, see docs/save.md): text colors `$C4:2524` instead of `$C4:24E4`, five
  windows and five borders. A valid slot shows its location, at x = `$70` "LV: " and the level (slot +`$09D`),
  at x = `$A8` "HP: " and HP (+`$06E`), a newline (`$8CA761` with `0A`), the boy's name and at x = `$70` "Exp: "
  with the experience (+`$09A`, 3 bytes). An empty slot shows "Empty" in color 3 (flag 8). Numbers are
  formatted by `$80B21F` (BCD, a comma every three digits, "67,890"). The cursor is the border of the chosen line
  drawn by `$8CBA8C`: the same tiles flipped both ways in reverse order (entries `$CBF7 - part`).

## Plain strings and name tables

Europe `0x50700-0x52260` (bank `$C5`) holds names, descriptions and menu strings as plain
0-terminated text, read through 16-bit pointers:

| Table | Address | Entries | Reader |
|---|---|---|---|
| alchemy names | `$C5:036F` | 35 | `LDA $C5036F,X` at `$8DBC81`, then `$8CA198` |
| alchemy descriptions | `$C5:03B7` | 35 | `LDA $C503B7,X` at `$8DB84B`, window `$03A5` |
| alchemy by formula id | `$C5:062B` | 45 | `LDA $C5062B,X` at `$8CD511` (with `$C5:05FD`) |
| weapon names | weapon record +2 | 15 | record layout only, reader not traced |
| armor names | armor record +4 | 40 | record layout only, reader not traced |
| menu strings | e.g. `$C5:2065` "Enter Character Name" | | name entry, read directly by pointer |

Map names: `0x2D8000` (US `0x2C8000`), records `[M|m] '.' name 0`, 127 entries, alphabetical
developer names (`ALARM ROOM`, `Alchemist Hut/Boss2`, ...). How the game uses them is not traced.

## Verification

- C++ and Python decode all 3080 texts to the same bytes and the same readable form
  (re-evermore `tests/test_text.cpp`, reference from `tools/text_dump.py --ref`).
- The game's own decompressor output, logged in Mesen at `$8CD147` (`tools/mesen/text_probe.lua`),
  equals `EuropeText.raw` in all 25 runs of a probe from power-on through the intro
  (`tools/text_probe_verify.py`).
- `soe.fonts.TextWindow` and the C++ port reproduce the window tiles and tilemap entries
  byte for byte in 14 dumps: the four name entry windows, the first credits page and nine intro
  subtitles (`tools/text_window_check.py`, `tests/test_text.cpp`).

Mesen runs for this need `--snes.port1.type=SnesController` (the portable settings.json has no
controller, so `emu.setInput` does nothing without it) and `--snes.ramPowerOnState=AllZeros`;
`tools/text_probe.py` passes both.

## Open

- The box-full path (`$8CA72B`) has not occurred in a dump yet.
- `A1-A8` value insertion is not modelled (the value formatting `$80B37A`; `$80B21F` is known, see the
  load menu).
- The "Load this game?" screen (`$8DD628`), the ring menu and the shop and status screens are not
  dumped yet.
- Item names other than weapons, armor and alchemy, and the readers of the weapon and armor
  name fields.
- Fonts outside the text engine: HUD digits, ring menu glyphs, the title's "Press START". Only the
  two VWF fonts above are located.
- The loaders of the border tiles and window palettes (only byte matches so far).

## USA, for comparison

US pointer table `$91:D000` (`0x11D000`, 3002 entries), token codec from SecretOfEverhack
(github.com/Gemini-Loboto3/SecretOfEverhack, `Encoding.cpp`, `hack/dec.s`; decompressor US
`$8CCD84`): `$00-$3F` character via `tbl_eng` (`0x11F3AE`), `$40-$7F` literal run, `$80-$BF`
digram (`0x11F32E`), `$C0 xx` word from dic1 (`0x11F46C` / `0x11F7D5`), `$C1-$FF` word from dic2
(`0x11F3EC` / `0x11F66C`, pointer slot 0 skipped). US and Europe text ids do not line up.

## References

- SecretOfEverhack: https://github.com/Gemini-Loboto3/SecretOfEverhack
- SoETilesViewer (`text.h`): https://github.com/black-sliver/SoETilesViewer
- r-bin/everscript (MIT): https://github.com/r-bin/everscript
