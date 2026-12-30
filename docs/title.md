# Boot sequence: power-on, Squaresoft logo, title scene

What Secret of Evermore (Europe) shows from power-on to the title screen, where every graphic,
palette, tilemap and register value comes from, and with which timing. Found by disassembling the
boot code and checked against Mesen2 dumps of a cold boot. re-evermore reimplements it in
`engine/scene/boot` (with `title_script*`) and checks every frame against the dumps, pass for pass (see "Lost
ticks"): registers, VRAM, CGRAM and OAM are equal in every frame 1 to 2616 without input (lightning, title text,
copyright, "Press START" and their fades included), and with Start at frame 2200 up to the switched-off frame
before the name entry. Open is the last pass of the no-input run (frames 2617-2621, the HUD from `UPD_LAYERS`) and the
attract sequence after it.

Reference code: [`soe/title.py`](../soe/title.py) (logo decoder and schedule, dump driver,
verification). Address conventions as in [rom.md](rom.md): `file = snes & 0x3FFFFF`.

## Frame numbering and ground truth

- Frame F is Mesen2's `ppu.frameCount` at the `startFrame` event. The first frame after power-on is
  F = 1. "State of frame F" means VRAM, CGRAM, OAM and registers at the start of that frame, i.e.
  what the PPU uses to draw it.
- The Europe ROM runs at 50 Hz (PAL, 312 lines). Every frame number here is a PAL frame.
- `tools/mesen/title_dump.lua` records, from power-on, for every frame: the raw PPU registers
  (`regs.txt`), CGRAM (`cgram.bin`, 512 bytes per frame), OAM (`oam.bin`, 544 bytes per frame) and an
  FNV-1a 32 hash of VRAM (`vram.txt`), plus full dumps (VRAM, CGRAM, OAM, WRAM, registers,
  screenshot) at chosen frames (`fNNNNN_*`). The registers are a mirror of the CPU writes to
  `$2100-$2133` in all mirror banks, with the PPU's write-twice latches (BG scroll latch, Mode 7
  latch shared by `$211B-$2120`, `$210D`, `$210E`, per-channel `$2132`). Mesen's decoded
  `emu.getState().ppu` fields are not used, so the values are what the game wrote.
- `notes.txt` lists HDMA enables and CPU writes to PPU registers during active display. Through
  frame 2300 HDMA is never enabled (`$420C` stays 0) and all display-time writes happen in forced
  blank, so "state at frame start" describes every frame completely.
- Mesen2 2.1.1 fills RAM randomly at power-on by default (`RamPowerOnState = Random`). Then two cold
  boots differ in VRAM at frame 1, CGRAM up to frame 29, OAM up to the first OAM upload, the RNG seed
  `$0133-$013A`, and the title scene starts one frame earlier or later from run to run (frame 390 on).
  The logo is the same in every run. The dumps therefore use the switches of the Slice-1 oracle
  (re-evermore `docs/slice.md`): `--snes.ramPowerOnState=AllZeros`, a controller in port 1
  (`--snes.port1.type=SnesController`) and SRAM cleared at the first instruction (`$808020`, done by
  `title_dump.lua`). Two such runs are identical in every register, VRAM hash, CGRAM and OAM through
  frame 2300. All frame numbers below are from this setup; with random RAM and no controller the title
  events come 2 to 3 frames later (setup 390, fade-in 509).

```
uv run python -m soe.title dump <out_dir> [last_frame]     # MESEN=<path to Mesen.exe>
uv run python -m soe.title verify <out_dir>                # logo schedule vs. the dump
```

re-evermore's `tests/test_title.cpp` reads the dump from `<rom dir>/../title/oracle/`
(`.local/title/oracle/` of the main working tree).

The script trace for re-evermore's `tests/test_script.cpp` (one line per main-loop pass: camera
variables, camera, first script slot, flags `$488-$4DF`, RNG) comes from `tools/mesen/title_script_trace.lua`
with the same switches, written to `<rom dir>/../title/script/script.txt` (`SOE_OUT`, `SOE_LAST`, `SOE_INPUT`
like `title_dump.lua`). The interpreter itself is documented in [scripts.md](scripts.md), "Interpreter".

Input: a portable Mesen2 2.1.1 setup whose `settings.json` has no `Snes` section has no controller
in port 1, and `emu.setInput()` silently does nothing (`$4218` and the game's `$0EC8` stay 0).
Mesen applies `--a.b=value` switches to its config (`ConfigManager.ProcessSwitch`); `soe.title`
passes them through `soe.mesen.run(args=...)`. With this portable setup the older scripts in this
repo that "mash Start" deliver no input either (not checked under the configuration they were
written with); the attract sequence loads its map on its own.

## Timeline of a cold boot (no input)

| Frames | Screen | Code |
|---|---|---|
| 1-29 | black (forced blank) | reset `$808020`, sound init `$8C8300`, logo load `$80B406` |
| 30-53 | Squaresoft logo, static | `$80B523` waits 24 frames |
| 54-308 | logo shimmer, "PRESENTS" fades in (64-145) and out (146-305) | loop `$80B66B`, 255 passes |
| 309-386 | black (`INIDISP = $8F`) | `$8085D8`, NMI off, APU upload `$8C830C` |
| 387-506 | black | title setup, map 97 load |
| 507-521 | brightness 1 to 15, one step per frame | |
| 507-1018 | camera pans right over map 97, x = F - 506 (1 to 512) | |
| 1019-1546 | camera pans up, y = 1546 - F (527 to 0) | |
| 1636-about 1760 | lightning sprites draw "SECRET of EVERMORE" | |
| 1855-2060 | "Copyright 1995 Square Soft / Licensed to Nintendo" fades in (1862-1884) and out (2037-2059) | |
| 2097- | "Press START" fades in (2099-2121) | |

## Reset `$808020`

1. `INIDISP = $8F`, native mode, stack `$1FFF`, D = 0, `PEA $0000` (boot kind, see below).
2. Writes every PPU register: `$2101-$210C` = 0, BG HOFS = 0 and VOFS = `$FF` (each written
   twice), `$211A` = 0, Mode 7 matrix A = D = `$0100`, B = C = X = Y = 0, `$2123-$212F` = 0,
   `$2130` = `$30`, `$2131` = 0, `$2132` = `$E0` (fixed colour black), `$2133` = 0.
3. DMA with fixed source `$808000` (a zero byte): all 64 KiB of VRAM and both WRAM banks are cleared.
   CGRAM and OAM are not touched.
4. Shadows: `$0106` (INIDISP) = `$8F`, `$0110`, `$0114`, `$0118`, `$011C` (VOFS of BG1-4) and
   `$011E`, `$0120` = `$00FF`.
5. RNG seed `$0133-$0139` from PPU counter and open-bus reads (`$2137`, `$213C`, `$213D`,
   `$2180`, ...), each word XORed with constants (`$DEAD^$63C7`, ...).
6. The boot kind on the stack selects the path: 0 (power-on, reset vector) calls `$8C8300`,
   `$80B5B6` (logo, not skippable), `$8C830C`, `$80B72B` (RTL); non-zero (soft reset `$8084C9`,
   which pushes `$0001`; reached from `$8EE120` and `$8EE3C7`) loads sound through `$8C84F1` and
   calls `$80B5B1` (logo, skippable with mask `$F0F0`). Then NMI on (`$4200 = $81`) and the main
   loop `$808B66`.

The build date string `11/22/95 10:12:47 AM` sits at `$80B72C`.

## NMI handler `$80823E` and the shadow registers

The NMI copies WRAM shadows to the PPU every frame (while NMI is enabled). Order of the writes:

| WRAM | Register |
|---|---|
| `$0106` | `$2100` INIDISP |
| (`$0F3C` = 0 and `$D9` != 0) | sprite tile lists `$15D8` (32-byte DMAs from `$7E6C91`) and `$163E` (2 x 64 bytes from `$7E72D1`), then OAM DMA of 544 bytes from `$7EAC42` |
| `$010A`, `$0108` | `$4209`, `$4207` (IRQ position) |
| `$011A/$011B`, `$011C/$011D` | BG4 HOFS, VOFS |
| `$0116/$0117`, `$0118/$0119` | BG3 HOFS, VOFS |
| `$0112/$0113`, `$0114/$0115` | BG2 HOFS, VOFS |
| `$010E/$010F`, `$0110/$0111` | BG1 HOFS, VOFS |
| `$0122`, `$0123`, `$0124` | `$2123-$2125` window selects |
| CGRAM queue `$1290/$1292`, 7-byte entries at `$1294` | CGRAM DMAs (address, source, size) |
| VRAM queue `$013B/$013D`, 8-byte entries at `$013F` | VRAM DMAs (VMAIN, source, address, size) |
| word queue `$1172/$1174`, addresses `$11F6`, data `$1176` | single VRAM word writes |
| `$0100/$0102` | frame counter, +1 |
| `$72` | `$420C` HDMA enable |
| `$4218` (or `$421A`) | `$0EC8` held buttons; `$0104` = newly pressed |
| `[$0125]` | per-frame callback (`$80858B`, an RTL, during the whole boot sequence) |

`$80858C` waits for the next NMI (frame counter change).

## Squaresoft logo `$80B5B6`

### Registers (`$80B3B0`, frame 7)

`OBSEL = $03`, `BG1SC = BG2SC = $00` (one 32x32 tilemap at VRAM `$0000` for both), `BG3SC = $08`
(VRAM `$1000`), `BG12NBA = $44` (BG1 and BG2 characters at VRAM `$8000`), `BG34NBA = $02` (BG3
characters at `$4000`), `BGMODE = $79` (Mode 1, BG3 priority, 16x16 tiles on BG1-BG3),
`TM = $05` (BG1, BG3), `TS = $02` (BG2), `TMW = TSW = 0`, `W12SEL..WOBJSEL = 0`, `CGADSUB = $63`
(half add on BG1, BG2 and backdrop), `CGWSEL = $02` (add the sub screen). The code clears the window
shadow `$0122` twice and never `$0123`/`$0124` (harmless, WRAM is zero after the reset).

The shimmer: BG1 (main screen) and BG2 (sub screen) show the same logo tilemap with slightly
different scroll offsets, averaged by colour math. BG3 carries "PRESENTS", unaffected by colour
math.

### Data (`$80B406`, frames 8-29, in forced blank)

| Source | Codec | Size | Destination |
|---|---|---|---|
| `$C7:0100` | LZSS (opcode 3, [compression.md](compression.md)) | `$1800` | VRAM `$8000` (BG1/BG2 4bpp characters) |
| `$C7:13A0` | LZSS | `$0800` | VRAM `$0000` (BG1/BG2 tilemap) |
| `$C7:163B` | LZSS | `$1400` | VRAM `$4000` (BG3 2bpp characters) |
| constant `$2000` | | `$240` words | VRAM `$1000` (BG3 tilemap: tile 0, priority) |
| `$C7:1B2D` | raw | 3 x `$20` | VRAM words `$08A0`, `$08C0`, `$08E0` (BG3 rows 5-7, "PRESENTS") |
| `$C7:0000` | raw | `$200` | CGRAM 0-255 |
| `$C7:1633` | raw | 8 | CGRAM 0-3 |

Then `$80B620` sets colours 2 and 3 to black and `$80B5FD` sets the scroll shadows: BG1 `$0128` /
`$FFBF`, BG2 `$0120` / `$FFC7`, BG3 `0` / `$000F`, `$0106 = $0F`.

Pitfall: CGRAM stores 15 bits. `$C7:0000` contains words with bit 15 set (colour `$81` is `$FFFF`),
the CGRAM keeps `$7FFF`.

When the data is complete (CPU time, measured): characters at frame 20, tilemap at 23, BG3
characters and BG3 tilemap fill at 29, "PRESENTS" rows, palettes and shadows at 30. The VRAM DMA of
`$C7:163B` and the CPU fill of the BG3 tilemap end in the vblank before frame 29, the rest happens
during frame 29.

### Loop `$80B66B` (frames 54-308)

After 24 frames of waiting (`$12 = $18`, frames 30-53) the loop runs once per frame. State in
direct page: `$02/$04` BG1 x/y, `$06/$08` BG2 x/y, `$0A` table index, `$0E` fade counter,
starting at `$0128`, `$FFBF`, `$0120`, `$FFC7`, 0, `$FFF5` (-11). Per pass, before the NMI:

```
$02 -= 1;  BG1 HOFS = $02 + word[$80B531 + $0A];  $04 += 2;  BG1 VOFS = $04
$06 -= 1;  BG2 HOFS = $06 + word[$80B551 + $0A];  $08 += 2;  BG2 VOFS = $08
$0A = ($0A + 4) & $3F            ; byte offset, so only every second word of each table is used
```

After the NMI, still in vblank, CGRAM colours 2 and 3 (forced blank around the writes, `$2100 =
$80`, then `$0106`):

```
a = $0E (old)
if a < $51:  $0E = a + 1; if $0E >= 0: v = $0E >> 2           ; fade in, v = 0..20
else:        $0E = a + 1; if a < $F1: v = (($F0 - a) >> 1) >> 2 ; fade out, v = 19..0
colour 2 = v, colour 3 = v >> 1                                 ; red channel only
```

The loop ends when BG1 VOFS reaches `$01BD` (signed compare): 255 passes, frames 54-308. Every pass
also calls `$80B506`: wait for NMI, then `if ($0104 & $0E6B) $0E69 = 1`, which ends the logo early.
On a cold boot `$0E6B = 0`, so the logo cannot be skipped; after a soft reset `$0E6B = $F0F0`
(B, Y, Select, Start, A, X, L, R).

`soe.title.logo_schedule()` reproduces all 255 passes; `verify` checks them against a dump.

### End (`$80B718`, frames 309-388)

`$8085D8`: wait, `$80857F`, `$0106 = $8F` (visible at frame 310), wait, `$72 = 0`. Then `$80858C`
and NMI off (`$4200 = 0`), so the registers stay as they are until the title setup. `$8C830C`
uploads the sound driver and song data (song table `$819903`) with interrupts off; this takes until
frame 388.

## Title scene (frames 386 and later)

The background of the title is map 97, loaded through the normal map loader. The map ID comes from
`$938006` (the header of the event script table, value 97, read by `$80B394` into `$0ADB`). From here
on the generic engine runs: map loader, tile animation, actors, event scripts (interpreter
`$8CEE44` runs a few times per frame), the NMI VRAM queues.

### Setup (frames 386-421)

- Frame 386: WRAM areas and OAM filled from fixed sources `$808DB1/$808DB2` (`$808EC5-$808F26`);
  OAM is all `$E0` from frame 386 to 1636.
- In forced blank (`$8EE08B`), visible from frame 387: `OBSEL = $00` then `$03`, `BG1SC = $00`, `BG2SC = $04`
  (VRAM `$0800`), `BG3SC = $08` (`$1000`), `BG12NBA = $22` (characters at `$4000`),
  `BG34NBA = $00`, `BGMODE = $39` (Mode 1, BG3 priority, 16x16 tiles on BG1 and BG2), `TM = $17`,
  `TS = $11`, `TMW = TSW = 0`, `CGADSUB = $42`, `CGWSEL = $02`; then `$909010` sets `MOSAIC = 0`,
  `TS = 0`, `CGADSUB = 0`. NMI copies resume. After frame 521 no register changes any more except
  BG1/BG2 scroll (checked through frame 2300).
- HUD/menu graphics: VRAM `$3E90` <- `$C4:3D44` (`$160`), `$1700` <- `$C4:1FF4` (`$A0`), `$3E80` <-
  `$C4:2054` (`$10`), `$3FF0`/`$3FE0` <- fixed words from `$8C:AFD9`/`$8C:AFDB`.
- CGRAM, in this order, visible from frame 387: colours 8-15 from `$C4:3EA4`/`$C4:3EAC`; 225-239
  from `$90:AD72`, 241-255 from `$90:AE12`, 193-207 from `$90:AD72` and then `$90:AE12`; 0-7 from
  `$C4:24E4`/`$C4:24C4`; 16-255 cleared (`$90CBF1`, fixed source `$808000`); 16-127 from the palette
  buffer `$7E61A7` (BG palettes 1-7 of the map). From frame 420: 225-239 and 241-255 again, colour 190
  from `$7E6303` (0), 0-7 again. This matches every frame 387-1635 (bit 15 of each word dropped).
- BG3 tilemap: `$8CB3C5` uses the Mode 7 multiplier (`$211B = $FF,$0F`, `$211C = $01`) and 32
  B-to-A DMAs from `$2134` (`$8CB407`) to fill `$7F:C800-$7F:CFFF` with the product `$0FFF`, then
  DMAs it to VRAM `$1000`. The second pass does the same with `$211B = $FF,$23` (word `$23FF`). The
  registers keep `M7A = $0FFF`, `M7B = $010F` from frame 387 and `M7A = $23FF`, `M7B = $0123` from
  frame 420 (the Mode 7 latch also takes the `$211B` bytes).
- Map 97 (48 x 47 cells): arrangement `$A9:B3CD` (LZSS) to `$7F:C300`, pointer table `$A9:B636`
  (opcode 7) to `$7F:0000`, record data `$A9:BA0C` (LZSS) to `$7F:11A0`, BG palettes 1-7 from
  `$9D:E6C3 + 32 * k` (families 285-291) through `$7E61A7` to CGRAM 16-127. Map graphics blocks are
  DMAed straight from ROM when they are stored uncompressed (`$8CCD04`/`$8CCD44`, two 64-byte halves
  per 16x16 block, e.g. `$DA:7C0F` to VRAM word `$54C0` and `$55C0`). CGRAM rows 1-7 and the BG
  characters match `soe.room` for map 97 except the animated slots (46 tiles around VRAM tiles
  844-877).
- Shortly before the fade-in: `$909404`/`$90946A` fill both BG tilemaps (VRAM `$0000` and `$0800`) for the start
  camera (0, 528).

### Running scene

- Brightness: `INIDISP` 1 to 15 in frames 507-521.
- Camera (`$0059/$005B`, BG1 and BG2 scroll = camera, VOFS = camera y - 1): x from 1 to 512 one pixel
  per frame (frames 507-1018), then y from 527 to 0 (frames 1019-1546). New tilemap rows and
  columns go through the NMI word queue (`$80840E`).
- Map 97 animates many tiles: 64-byte uploads through the VRAM queue to VRAM `$A800-$B400` almost
  every frame (`$80840B`, sources in banks `$D9`, `$DA`, `$DD`, `$E0`).
- Title text: BG3. Lightning: actors with sprite tiles streamed through `$15D8`/`$163E`
  (VRAM `$C000` and up) and palette rows 12-13 from bank `$90` (`$90:BE..`, from frame 1636).
- Copyright and "Press START" are sprites; their palettes fade through the CGRAM queue in steps every
  two frames: copyright in at 1862-1884, out at 2037-2059; "Press START" in at 2099-2121.

### VRAM of the title scene (reimplemented, every displayed frame 507-2616 matches)

Frames 387-506 are in forced blank; the loader's single steps are not reproduced there, only their
result from frame 507 on (BG1 tilemap filled in 505/506, BG2 in 506/507; frame 506 catches the BG2
fill half done).

- Map graphics at VRAM `$4000`: first `$9091E2` DMAs the decompressed Block 3 (the three planar
  stamp slices, `$11DC` bytes for map 97) from `$7F:11A0` to `$4000`, using VRAM as scratch; then the
  16x16 blocks of all slots overwrite their tiles (`$8CCC4F`, the in-game tile decoder, DMAs straight
  to VRAM). Tiles no slot uses keep the planar bytes or older content (logo graphics).
- BG3 tilemap `$1000-$16FF` from the buffer `$7F:C800` (`$8CB39C`): `$0FFF` everywhere, the HUD
  rectangle of `$8F87D4` (x 3, y 24, 28 x 4 cells) `$23FF` (`$8CB3AD`). `$1700` <- `$C4:1FF4`, `$3E80`
  <- `$C4:2054`, `$3E90` <- `$C4:3D44`, `$3FE0`/`$3FF0` filled with the bytes at `$8CAFDB`/`$8CAFD9`.
- Tilemap fill `$909380`: clear the 32x32 map (DMA from the zero at `$808000`), then 17 x 15 cells from
  column `HOFS >> 4`, row `(VOFS + 1) >> 4`, each `[$7F:[$7F:cell*2] + 0 or 2]` (BG1 or BG2 word of the
  cell's record) at tilemap `(row & 31) * 32 + (col & 31)`.
- Streaming `$9098FF`, once per main-loop pass, BG1 (`$02 = 0`, record word +0) then BG2 (`$0400`, +2):
  if `(VOFS + 1) >> 4` changed, the new row (`r + 14` when moving down, `r` when moving up) is built
  from 17 cells into a 32-word ring buffer at `$097A` (BG1) / `$09BA` (BG2), index `col & 31`, and the
  whole 64-byte buffer goes to tilemap row `row & 31` through the NMI DMA queue (VMAIN `$80`). If
  `HOFS >> 4` changed, the new column (`c + 16` or `c`) is built from 15 cells into `$08FA` / `$093A`,
  index `row & 31`, and the whole buffer goes to tilemap column `col & 31` with VMAIN `$81`. The buffers
  keep stale entries; they are part of the result.
- Cells outside the map are not clamped: the cell index `row * width + col` simply runs past the
  pointer table. Row 47 of map 97 (one below the last) is visible in VRAM and reads the record area,
  and some of those "pointers" point into the LZSS ring buffer `$7FA000`. The model of bank `$7F`
  therefore holds: pointer table (`w*h` words), records `[BG1, BG2, collision, 0]` at
  `w*h*2 + 8k`, one spare slot after the last record pre-filled with its own address (four times),
  the LZSS ring (`ring[i & $FFF] = output[i]` over Block 1 and Block 3, the last decompressions), the
  first `2 * channels` bytes of the ring overwritten with the frame-0 graphic of each animation channel
  (`$90A0E5`), the prefix-summed graphics list at `$C300`, and the BG3 buffer at `$C800`. Checked
  against the WRAM dump of frame 507.
- Tile animation `$90A1B9`, once per main-loop pass. Per channel: `timer = timer - 1`; while it is
  still >= 0 nothing happens. Otherwise `frame = (frame + 1) % frames`, `timer += ticks[frame]` (so the
  new value is `ticks - 1`), and the new frame's block is copied raw from ROM (pointer from `$EF0000`,
  +1 skips the info byte) in two 64-byte DMAs to word `(s & $E0) | ((s << 1) & $FE00)`, `s = slot * 32`,
  slot = channel + `$1070` (first animated slot + 128), and to that word `| $100`. At most 10 uploads
  per pass: after the tenth the remaining channels only count down (`$90A273`) and catch up in the
  next pass. All timers start at 0, so the first pass advances every channel. Section 2 format:
  `[channels:1][length:2]`, per channel `[start:1][frames:1][offset:2]`, per frame `[ticks:1][graphic:2]`.

### Lost ticks (CPU load)

`title_dump.lua` writes `ticks.txt`: the number of passes of `$90A1B9` completed before each frame.
Up to frame 1636 there is one pass per frame (frame 507 has 2, frame F has F - 505). During the
lightning, the copyright fades and the final fade-out the main loop needs more than a frame: about 41
passes per 50 frames in 1700-1750, 2000-2150. Then a frame shows the state of the previous pass. A
probe (`tools/mesen/title_lag_trace.lua`) shows the NMI interrupting the main loop in actor code
(`$8FA1xx`, `$909DEx`), not in the frame wait `$80858F`: these are real overruns that depend on CPU
cycles. A reimplementation without a CPU can follow the passes (one per frame) but not predict which
frames the original drops.

`tools/mesen/title_sprite_probe.lua` logs every NMI with the pass counter `$0B19`, `$D9`/`$0F3C` and the queue
indices; `tools/title_passes.py` turns the log into `nmi.txt` (per frame: the NMI before it, whether the pass was
complete, how many CGRAM queue entries it sent) and `passes.txt` (per pass: frames since the previous pass). With these
a frame maps exactly to a pass: frame F shows the state after pass t of its NMI; when that NMI came in the middle of
pass t (`$D9` = 0), OAM and sprite tiles are still those of pass t - 1 (they only go out after the finalize), CGRAM is
t - 1 plus the queue entries pass t had made so far (the CGRAM queue is gated by `$0F3E` only), and the BG queues
(`$013B` ring, stamp words, gated by `$0F3C` only) are half sent.

Passes at the end of the title: after the last pass the idle loop `$8F97C8` waits for an NMI, then `$8EE563` waits for
the next one before its first step, so the fade-out starts one frame later than a pass-per-frame model suggests
(Start at 2200: brightness E in frame 2205).

### Camera and the event script of map 97

The camera moves towards a target held in event-script variables: `$7E242B` (`$2258 + $1D3`) target
x, `$7E242D` (`$2258 + $1D5`) target y, `$7E242F` (`$2258 + $1D7`) speed (`$10` = one pixel per pass).
Values in the dumps: x 512 from the start, y 528 until the x target is reached, then 0.

The enter script of map 97 starts at `$93E48C` (`soe.script.enter_script_addr(rom, 97)`; disassembly
with `soe.script.walk`). Structure:

- `+0000-+000C`: set flags, `IF` on a flag skips the whole intro (`+02F8`).
- `+0017 SET_TWO D3 01 D5 01 00 42`: camera variables `$1D3 = 0`, `$1D5 = $42` (528 / 8).
- `+001E MUSIC 06`, then `TP_ENT_SUB` places the boy (`$50`) and the dog (`$51`) off screen.
- `+0041-+0045`: writes to `$1D7` and `$1D3` (speed and x target).
- `+004A-+0085`: loop with `YIELD2` until the camera reaches the target; inside, `IF_NOT` on a flag
  (`85 95 04`) is the Start branch: `FADE_OUT`, `SLEEP $0F`, object state, then to `+02CE`.
- `+0087-+00C8`: the same for the y pan.
- `+00CA-+01E8`: the title: `SLEEP $5A`, NPC/object setup (`LOAD_NPC_B`, `SET_SPRITE`), then a loop
  with three `?DRAW_LIGHTNING` (`$B5`) per pass.
- `+01E8-+02CE`: `?OP_7SUB` (`$97`) loops (palette fades of the copyright and "Press START"
  sprites), `SET_SPRITE`, `SLEEP`s.

The operator bytes of the expressions are still undecoded (docs/scripts.md), so the conditions are
read from the dumps, not from the script.

### Lightning and random numbers

The lightning is an effect, not an actor: script opcode `$B5` (`$8CEC1C`, 8 expressions: type, owner, start x, y,
z, target x, y, lifetime) calls `$90DCE3`, which takes the next of 8 effect slots (`$2C` bytes at `$7E6387`, ring
pointer `$0EC4`, taken even if busy). Type `$1A` (record `$90:DB19`) loads OBJ palette `$90:BEB0` through `$90CDA3`
(cache `$127A`, rows searched 4, 5, 0, 1, 2; free rows 4, 5, 0, 1 after `$90CE43` drops rows no actor's +`$75`
names) and sets handler `$14`. At the end of the actor pass `$8FAF5F`, `$90DE81` runs every live slot in slot order:
`$90DFCC` decrements the lifetime (frees the slot below 0) and draws the bolt with `$91CA79`: from the start point
towards the target (screen pixels), while max(|dx|, |dy|) >= 12, a direction from `$80AEAB` (256 steps, octant
division through `$4204` and the table `$80:8B25`) is shifted by ((r & `$7F`) >> 1) - `$20` with the carries of the
65816, rounded to multiples of 8, and the segment (metasprite, dx, dy) comes from the 7-byte table `$C9:060A`. Each
segment is a direct `sprite_compose` call (`$91CA8D`). In the pass these come before the tile animation takes its
share of the sprite budget (`$90A288`) and before the display list.

Random numbers come from `$80859B`, a 4-word add-with-carry generator over `$0133-$0139`; the carry on entry matters.
The seed comes from PPU counters and open bus at reset (`$8081A1`); with the Slice-1 oracle setup it is
`FA 75 97 EF C8 B9 CD B6` at frame 507. Draws per pass, in order: the event scripts (carry clear), one draw in
`$8FDC7A` (from `$8FDBDE`), the bolt segments (carry set), and then the idle loop `$8F97C8`, which draws as often as
the rest of the frame allows (path search for actors, 0 to 3 times). The idle draws cannot be predicted without a
cycle model, so re-evermore takes the state at the start of every pass from the script trace in its test. The
carry of the `$8FDC7A` draw is left by `$8FDBFD`, which counts passes that took more than one frame (`$107C`): on the
third such pass in a row it compares the active actor count `$1072` with the limit `$1078` and leaves carry set when
the count is at least 5 (once in the no-input run, pass `$4D0`). Rarely `$8FDBDE` itself draws twice (timer `$0E9A`,
frames 1602, 1783, 2103, ...), never during the lightning.

The actors of the title (`LOAD_NPC_B` id `$20`, record `$8E:BDB2`, three times): blocks of `$8E` bytes from
`$7E3DE5` with the free list `$3DE3`, the waiting list `$3DE1` and the chain `$3DDF` (anchors `$3D85`, `$3D83`,
`$3D81`, link +`$5E`); `$8FB055` fills the block, `$8FC446` moves it to the chain and starts the action of record
+`$32`, `$90CD19` gives palette row 4 without a palette. The bolt head (anim `$CA:5DA3`) loads `$90:BED0` into row 5
through animation opcode `$4B`, the copyright/"Press START" actor `$90:BEF0`. Their fades are opcode `$97`
(`$8CE8B2`): colours p6 to p6 + p7 of the palette buffer `$7E6187`, blended towards colour p5 by p4/256 (`$90D36F`,
0 = source, `$100` and up = target), then p1-p3 added per channel with clamping, written to `$7E65F1` and queued, p7
colours (one less than computed).

### Timing of the pan

The scroll registers move exactly one pixel per frame: BG1/BG2 HOFS = F - 506 for F = 507-1018
(VOFS = 527), then VOFS = (1546 - F) - 1 for F = 1019-1546 (HOFS = 512), checked in every frame of a
dump. Pitfall: sampling the camera variable `$0059/$005B` in WRAM at the start of a frame shows
apparent stalls and double steps, because the main loop updates it
while the frame is being drawn. The registers, which the NMI copies from the shadows, have none.

## Inputs

Probed with `tools/mesen/title_probe.lua` (`SOE_INPUT`, button held for 2 frames, controller in port
1, SRAM empty). Frame numbers are approximate (these probe runs used Mesen's random power-on RAM, see
"Frame numbering").

| When | Button | Effect |
|---|---|---|
| logo (frame 100) | Start | none; `$0E6B = 0` on a cold boot, the logo always runs to the end |
| black setup (frame 400) | Start | none, the pan starts as usual |
| pan (frame 700) | Start | fade out at once (brightness 14 to 0 over frames 701-715), black until 811, title with copyright fades in (812-826), stays until 960, fades out (961-975), then the name entry ("Enter Character Name") fades in from 1083 |
| lightning (frame 1700) | Start | none, the sequence continues |
| copyright (frame 1950) | Start | no immediate effect; the copyright runs out, and as soon as "Press START" is fully shown (2125) the screen fades out (2125-2138) and the name entry follows (fade-in from 2241): the press is acted on later |
| "Press START" (frame 2200) | Start | fade out after 4 frames (2204-2217), black until 2319, name entry fades in (2320-2334) |
| "Press START" (frame 2200) | A or B | none |

How Start works: at the start of every main-loop pass (`$8EE3FB`) the game sets flag `$495` (`$22EA` bit 5)
when flag `$493` is set and Start is newly pressed (`$0104` bit 12). The enter script of map 97 sets `$493`
first thing and tests `$495` in its pan loops (`IF_NOT 85 95 04`): during the pan it fades out, stamps the
title text (map object 0 to state 13), moves the camera to (512, 0) at 16 pixels per pass, shows the copyright
and ends; later it tests `$495` only after the copyright, so a press during the lightning or the copyright takes
effect there. Verified tick for tick for a press at frame 700 (re-evermore `tests/test_script.cpp`).

Without input "Press START" stays until frame 2600 and then fades out on its own; the demo follows, see
"Demo" below.

With an empty SRAM the game skips the title menu and goes straight to the name entry; the menu with
"load" needs a valid save (step S3). On a cold boot the SRAM file of Mesen only holds the byte
`$306000 = 1` that the boot code writes (`$808B8A`).

## Demo

Without START the title script sets flag `$49A` (`$93E753`). `$808BED` then skips the name entry and starts a new game on
map 49, whose enter script calls `$93D35B`. The demo is made of scripts, not of recorded buttons: maps 24, 10, 25, 26, 16
and 84 have a branch for flag `$49A` in their enter scripts, `$93D381` (`CALL_SUB $59`) counts the scenes in `$2439`, shows
the names (texts 418 to 433) and changes the map. After the last page opcode `$AB` does a soft reset. START leaves the demo
for the name entry or the load menu. `SOE_DEMO=1` with `python -m soe.slice` records it. Details with frames: re-evermore
`docs/slice/eingaben.md`.

## Open

- The last pass of the no-input run (frames 2614-2617): `CALL_ABS24b $23ED` sets flag `$497` and runs `UPD_LAYERS`
  (layer registers from `$0F82-$0F85`, the HUD), sent through the BG queue over three lag frames; CGRAM 8-15 at 2620,
  `$8F` at 2621. After it the game loads map 49 and starts the demo.
- The soft-reset path (`$80B5B1`, sound through `$8C84F1`) was read in the code but not run.
