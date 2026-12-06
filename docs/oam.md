# OAM building, sprite VRAM slots and OBJ palettes

Analysis of the Europe ROM, complementing [sprites.md](sprites.md). Goal: enough detail to rebuild the OAM shadow,
sprite VRAM and OBJ CGRAM byte for byte. DP means D = $0000; the shadow is `$7E:AC42` (544 bytes) with DBR = $7E.
Points marked **unverified** are read from code only; everything else is verified by the rebuild in re-evermore
(`engine/sprite/sprite_snes.cpp`, test `sprite_matches_oracle`, see "Verification" at the end).

## Frame lifecycle

Order: compose calls, finalize `$808FED`, NMI, frame wait `$80858C`, reset `$808F84`.

- Full init `$808E99`: `$95AE[0..$FF]` and `$AABC[0..$BF]` = $FF (DMA from fixed byte `$808DB1`); all 544 shadow
  bytes = $E0 (from `$808DB2`), `$143A = 0`, the same fill DMAed to OAM; `$D3 = 0`, `$D5 = $FFFF`, `$D7 = $40`;
  lists built (below), continues at `$808F8B`.
- Finalize `$808FED`: if `$D3 < [$143A]`, entries from `[$143A]` down to `$D3` get $E0 in all four bytes;
  `[$143A] = $D3` (high-water mark); queue terminators `$15D8[CB] = 0`, `$163E[CD] = 0`; `D3 = 0`, `D5 = $01FF`,
  `D7 = $40`, `D9 = 1`. The high table (+$200..$21F) is never refilled: bytes past the last group written keep
  older bits, so the shadow persists across frames. If compose runs after `$808E99` before any finalize,
  `D5 = $FFFF` wraps the first high-table byte to offset 0. This does happen: after each of the six full inits
  in the slice a compose runs before the next finalize (verified by the rebuild).
- NMI `$80823E`, only if `$0F3C == 0 && $D9 != 0`: 8x8 queue: VMAIN $80, DMA mode 1 to $2118, source `$7E6C91`
  running on; per nonzero word `$15D8[i]`: VMADD = word, 32 bytes. 16x16 queue, source `$7E72D1`: per nonzero
  word `$163E[i]`: 64 bytes to addr, 64 bytes to `addr | $0100`. Then OAMADDR = 0 and $220 bytes from `$7EAC42`.
  When skipped, OAM is not transferred either. If `$0F3C != 0` while `$D9 = 1`, the next reset clears the queues:
  the slots count as loaded but their tiles never reach VRAM (does not happen in the slice).
- The CGRAM queue (`$808393`) is gated by `$0F3E` only, independent of `$D9`: palette uploads also go out in frames
  whose sprite transfer is skipped.
- Reset `$808F84`: returns if `D9 == 0`; else `D9 = 0`, `CB = CD = CF = D1 = 0`, both used lists spliced onto
  their free lists, budget `$D8 = $96` (150).
- The budget is shared with the BG tile animation `$90A1B9`: at `$90A288` it subtracts 12 per animation frame it
  uploaded this frame (DP `$02` counts down from 10 per upload, so `$D8 -= 12 * (10 - $02)`). The subtraction is
  16 bit over `$D8/$D9` (`$D9` is 0 there, after the reset) and clamps at 0. In map frames with tile animation the
  sprites get less than 150 (title copyright, frame 1856: `$D8 = $66`, so only 14 of 18 new 16x16 chunks load and
  the other four appear a frame later).
- High-table packing: entry k's bits go to `$AC42 + $200 + k/4`. `D7` steps 1, 4, $10, $40; when `D7 << 1` has
  bit 7 set a new byte starts (`D5++`, `D7 = 1`, byte overwritten), later entries OR into it. Size bit = `D7 << 1`,
  X bit 8 = `D7`.

## sprite_compose `$809032` / `$80903F`

- `$809032` sets `$07 = $CE`; `$80903F` (display-list walker) only clears bit 0 of `$07`, which there is the high
  byte of node +$0A (16-bit `STA $06`), so the mask is per node. The node's `$06/$07` word comes from `$8FC708`
  (base `$CC20`, `$CC30` or `$FC20` from entity +$3C, +$18 and +$10, ORed with entity +$0C or `$0200` when +$0C is
  0); see sprites.md "Display list".
- Inputs `$02`/`$04` X0/Y0 (16 bit), `$06` attribute base, `[$26]` metasprite; count 0 returns.
- Bounding-box pre-cull only if count >= 3 (h2/h3 signed left/top, h4/h5 unsigned width/height, neg = bit 15):
  ```
  L = sx(h2) + X0
  if L < $100u: R = L + h4; fastX = R < $100u
  else: if !neg(L - $100) reject; if neg(L + h4) reject; fastX = 0
  T = sx(h3) + Y0
  if T < $E0u: fast = fastX && T + h5 < $E0u
  else: if !neg(T - $E0) reject; if neg(T + h5) reject; fast = 0
  ```
  count < 3 always takes the slow path.
- Chunks in order 0..count-1 (stride 5, chunk 0 gets the lowest OAM index). Before each: `if (D3 & $FE00)
  return` (128 entries). flags bit 0 selects 16x16. The chunk offset (start = dataoff, +5 per chunk) is an 8-bit
  index register, so it wraps at 256. Byte offsets inside a chunk at offset o: slow path x at `(o + 1) & $FF`, y and
  block at x + 1 and x + 2 (16-bit index by then); fast path x at `(o + 1) & $FF`, y at `(o + 2) & $FF`, block at
  y + 1.
- Slow 8x8 `$80911D`: `x = sx(c1) + X0`, `y = sx(c2) + Y0`; skip if neg(x+7), !neg(x-$100), neg(y+7) or
  !neg(y-$E0); then the slot (below), skip on failure. OAM `+0 = x`, `+1 = y`, `+2 = slot`,
  `+3 = ((flags & [DP $07]) + [DP $06]) & $FF` (added, not ORed). High bits: new byte = `(x >> 8) & 1`, otherwise OR `D7`
  if `x & $8000`.
- Slow 16x16 `$8091FC`: same with -15 (`CMP #$FFF1`); `+2/+3 = tile16[s] | (((flags & [$07]) + [$06]) | nt16[s]) << 8`;
  high bits: new byte `((x >> 8) & 1) | 2`, otherwise `(D7 << 1) | (x & $8000 ? D7 : 0)`.
- Fast path `$8092EA` (no culling): `x = (c1 + X0) & $FF`, `y = (c2 + Y0) & $FF` (8-bit adds), X bit 8 = 0;
  high bits: 8x8 new byte STZ, 16x16 new byte 2, otherwise OR `D7 << 1`.
- Tables `nt16 = $809478[s]`, `tile16 = $8094D8[s]`, `vram16 = $809538[2s]`, all 96 entries equal to:
  s < 32: tile = $80 + (s & 7) * 2 + (s >> 3) * 32, nt 0, VRAM word $6000 + tile * 16;
  s >= 32: q = s - 32, tile = (q & 7) * 2 + (q >> 3) * 32, nt 1, VRAM word $7000 + tile * 16.
  8x8: tile = slot ($00-$7F), nt 0, VRAM word $6000 + slot * 16 (`$80A4E4`).

## Slot allocators

| | 8x8 | 16x16 |
|---|---|---|
| slots | 0-$7F | 0-$5F |
| block -> slot (byte per block) | `$7D51[block]` | `$97B2[block]` |
| slot -> block (word) | `$95AE[2s]` | `$AABC[2s]` |
| next A / prev B | `$96AE` / `$9730` | `$AB7C` / `$ABDE` |
| free / used sentinel | $80 / $81 | $60 / $61 |
| load cost / buffer | 3, 32 B at `$6C91 + CF` | 7, 128 B at `$72D1 + D1` |

- Lookup: `s = map[block]`; hit if `slotblock[s] == block` (word). `map` is never cleared; a stale s reads past
  the table into the link arrays or the OAM shadow, so emulate the WRAM bytes literally.
- The 8x8 map has room for blocks 0-$185C only: `$7D51 + block` reaches the slot-to-block table `$95AE` at block
  $185D. The title lightning uses 8x8 blocks $1881-$1889, so the loader writes their slot numbers (0-8) as bytes
  into `$95D2-$95DA`, the words of slots 18-22; later lookups of those blocks read the map from there. This, not
  the reserve bug, is the source of the odd slot-to-block words (`0100 0302 0504 0706 FF08`) seen from the
  lightning on (frames 1635-2600).
- Hit: unlink s, insert at the head of the used list (`$80916B`).
- Miss (`$80919D` / `$80927C`): `if D8 < cost: skip`; `s = A[free]`, skip if the free list is empty; `D8 -= cost`
  (budget shared by both paths). Loader `$80A4B4` / `$8096FD`: pop free head, push on used head,
  `map[block] = s`, `slotblock[s] = block`, append the VRAM word to `$15D8[CB]` / `$163E[CD]`, decode into the
  buffer (`decompress_sprite`; raw path `$80A7F9` / `$80A2DF`; bank = byte2 + $52/$5A compressed, + $D2/$DA raw).
  The old block's map entry stays stale.
- Aging at reset `$808F8B`: the used list is appended head-first to the tail of the free list and emptied. A slot
  used this frame is never evicted this frame; next frame never-used slots go first, then last frame's slots from
  the last touched to the first.
- Initial state `$808F42`: free list 0..$7F in order (A[$80] = 0, A[i] = i+1, A[$7F] = $80, B mirrors), used list
  empty; same for 16x16 with $60/$61.
- Reserve `$808DB4` (callers `$80C217`, `$80C225`, `$80C9B7`, `$80C9C5`), VRAM word range `$2E..$30`: 8x8
  `t0 = ($2E & $1FF0) >> 4`, `t1 = min((($30 & $1FF0) >> 4) + 1, $80)`, each slot in [t0, t1) unlinked and
  self-linked; 16x16 `[(max(t0 - $80, 0) >> 2) & ~7, ((t1raw - $80) >> 2) | 7)` if `t1raw >= $80`. Bug: runs
  8-bit and writes $FF to `$95AE + s` / `$AABC + s` as a byte (corrupts slot s/2's word). Reserve and unreserve
  are not called up to the first playable map (map 70), so this part is **unverified**.
- Unreserve `$808E51`: for s = $7F..0 (and $5F..0) with `A[s] == s`, insert s at the free head.

## OBJ palettes

- `$8F803C` copies two character records (MVN `$8EB678` -> `$7E0A26` boy, `$7E0A70` dog); palette pointers at
  `$0A2F` / `$0A79`.
- Loader `$90CF5D` (A = pointer in bank $90, X = 2 * pal): colours 1-15 to the CGRAM shadow `$7E6289 + 32 * pal`
  (shadow base `$7E6187` = colour 0) and `$90CFDB` (Y = $010F): source `$90:ptr + 2`, CGRAM 129 + 16 * pal,
  30 bytes via `$8085FA` (direct DMA in forced blank, else 7-byte queue entries at `$1294+`, write index `$1290`,
  ring $E0, NMI `$808393`). Colour 0 is not written here.
- Per-slot cache of the loaded pointer `$127A + 2 * pal`; loaded only when it differs. The cache is reset to 0 on
  map changes but CGRAM keeps the old colours (rows 0, 1 and 5 in the villa 1995, checkpoints 43-51).
- Other writers of the OBJ rows in the slice: the colour fades of opcode `$97` (title copyright and "Press START",
  row 0 via `$7E65F1`), the white flashes (checkpoints 33 and 57 set colour 128 + 16 * 7 to `$7FFF`) and the
  CGRAM clear at power-on. Colours from bank $90 have bit 15 clear; CGRAM keeps 15 bits.
- Boy (pal 6) `$D0CC52` (also `$8F8255` / `$8F9326`), dog (pal 7) `$D0CC5F`; enemies `$D0CD3E` (pal 0 from
  record +$09, pal 1 from +$0B), pal 3 at `$D0CEA1`; full assignment **unverified**.

## State for a restore from a WRAM dump

The blob `$7E7D51-$7EAE61` (maps, slot tables, links with sentinels, OAM shadow), DP `$CB $CD $CF $D1 $D3 $D5
$D6 $D7 $D8 $D9`, `$143A`, the queues `$15D8-$16xx`, the buffers `$7E6C91-$7E7D50`; palettes `$127A-$1289`,
shadow `$7E6187-$7E6386`, queue `$1290-$1373`, records `$0A26-$0AB9`. VRAM is not in WRAM: decode
`slotblock[s]` into every slot that is not self-linked (reserved slots belong to other code). With `$D9 = 1`
(after finalize, before NMI) the queues hold uploads not yet in VRAM.

## Verification

re-evermore replays a trace of every call into this engine (`tools/mesen/sprite_trace.lua`: compose calls with
their DP inputs, init, reset, finalize, NMI flags, the tile-animation budget cut, palette loads, foreign VRAM and
CGRAM writes) from power-on through the slice oracle's run and compares at every checkpoint up to the first
playable map (frames 68-19233, 73 checkpoints):

- OAM (544 bytes), sprite VRAM `$C000-$FFFF` and CGRAM 128-255 byte for byte at all 73 checkpoints.
- The OAM shadow after every finalize (4982 frames with a changed shadow) and `$D8`/`$D3` at every compose call.
- The restore from a WRAM dump: restored at each checkpoint after finalize, replayed to the next, OAM and sprite VRAM
  equal (60 of 60).
- The display list rebuilt from the entity chain in WRAM gives the same compose calls in the same order as the
  game (56 checkpoints with actors).

Direct callers of `$809032` in the slice: `$8CBC31`/`$8CBC37` (name entry cursor), `$8FC619` (HUD portrait
`$CD3F03`, from frame 18948), `$91CA8D` (frames 1634-15385, e.g. metasprite `$CD556B`: lightning segments, see
title.md). In map frames the order is: NMI, reset, tile animation (budget cut), direct calls, display list, finalize;
in the title the lightning segments come before the budget cut (they are drawn in the actor pass `$8FAF5F`, the
tile animation runs later in `$90983E`), verified frame by frame by re-evermore's title test. Not exercised
and still unverified: reserve/unreserve, the `$0F3C` skip with pending uploads, queue lengths past one frame
without reset.
