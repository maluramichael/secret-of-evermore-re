# Boot sequence: power-on, Squaresoft logo, title scene

What Secret of Evermore (Europe) shows from power-on to the title screen, where every graphic,
palette, tilemap and register value comes from, and with which timing. Found by disassembling the
boot code and checked against Mesen2 dumps of a cold boot. re-evermore reimplements it in
`engine/scene/boot` and checks every frame against the dumps: the registers match in every frame
1 to 2300, CGRAM and OAM in 1 to 1635, VRAM in 1 to 386 (the whole logo), and 11 checkpoints of the
Slice-1 oracle (frames 68 to 1635). Open are the VRAM of the title scene (map building, tile
animation, title text) and the sprites from frame 1636.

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

Input: a portable Mesen2 2.1.1 setup whose `settings.json` has no `Snes` section has no controller
in port 1, and `emu.setInput()` silently does nothing (`$4218` and the game's `$0EC8` stay 0).
Mesen applies `--a.b=value` switches to its config (`ConfigManager.ProcessSwitch`); `soe.title`
passes them through a wrapper of `soe.mesen.run`. With this portable setup the older scripts in this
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

Without input "Press START" stays until about frame 2596 and then fades out on its own (what follows
was not recorded).

With an empty SRAM the game skips the title menu and goes straight to the name entry; the menu with
"load" needs a valid save (step S3). On a cold boot the SRAM file of Mesen only holds the byte
`$306000 = 1` that the boot code writes (`$808B8A`).

## Open

- VRAM of the title scene: map graphics as the loader places them (the block DMAs and the
  `$7F:11A0` upload), the HUD loads, map tile animation (room section 2) with its timing, the tilemap
  fill at frame 507 and the streaming of rows and columns through the NMI word queue.
- Sprites and their palettes from frame 1636 (lightning, copyright, "Press START"): actor engine and
  the palette fade of the CGRAM queue.
- The camera path (start frame 507, one pixel per frame, 512 right, 528 up) is taken from the dump;
  the event script of map 97 that drives it is not decoded.
- The soft-reset path (`$80B5B1`, sound through `$8C84F1`) was read in the code but not run.
- What runs after "Press START" without input (attract demo) was not recorded past frame 2600.
