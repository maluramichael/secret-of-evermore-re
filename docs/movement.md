# Player movement, collision and camera

How the field moves the controlled character, collides with the map and other actors, and scrolls the camera.
Derived from the Europe/PAL ROM with Mesen2 instruction traces (`tools/mesen/movement_capture.lua` with
`MOVE_TRACE`, rendered by `tools/exec_listing.py`) and static disassembly (`tools/text_disasm.py`). Verified by
re-evermore (`engine/world/movement`, `engine/scene/player`, `tests/test_movement.cpp`): from the slice checkpoint
`72-erste-spielbare-karte` (map 70) the rebuild reproduces eleven scripted Mesen runs frame by frame, including all
actor blocks, the camera, `$0F38`, OAM, sprite VRAM, BG1/BG2 scroll and tilemaps and CGRAM (3074 frames: straight
lines with stops, the four diagonals, head-on into walls, sliding along walls into inner corners, the corridor below
the pad, the run button, the oracle's own route to the bazooka container, and three runs with the boy poked to
another position: camera clamp at both map corners with the 8 px speed limit, and walking into the two NPCs).

All addresses are Europe ROM, code in the FastROM mirror (`$80-$BF`). Entity offsets are relative to the actor
block (boy `$7E4E89`, dog `$7E4F37`, monster slots from `$7E3DE5`, see [sprites.md](sprites.md)).

## Frame order

Main loop of a field frame (`$8EE3EF`), the parts that matter here:

| Routine | Work |
|---|---|
| `$8FAF5F` | actor loop: step the global phase `$0F38`, then per actor of the chain `$3DDF` (via `+$5E`): refresh `+$3C`, height, timer, control `$8FCBB3`, animation tick `$9080D2` |
| `$8FB01A` | effect list `$6387` (not used on map 70), then the step trigger of the controlled actor |
| `$8F8979` | HUD box (BG3 queue), not camera |
| `$90983E` | field frame: palette cycles, objects, tile animation (`$90A288` takes 12 sprite load points per BG tile upload), camera `$909E98`, tilemap streaming |
| `$8FC5B3` | display list: per actor `$8FC708` (writes the sort key to `+$84`), then the HUD figure directly (`$8FC615` -> `$809032`) |
| `$8096BA`, `$808FED` | display-list walker, finalize |

## Step size and the phase `$0F38`

Movement is not done by the control code. Input picks a facing and an animation script; the walk script itself
moves the actor: `22 <body> 08 C2 06` sets a body, waits 8 frames and executes opcode `$42` (with bit 7 = last
opcode of the tick) with operand 6. Because a wait keeps the cursor behind the wait opcode, `$C2 06` runs in every
frame of the wait.

Opcode `$42` (`$D08671`, 8-bit A, B = 0 from `TDC` in the dispatcher): distance = `(operand + $0F38) >> 2`; a
negative operand gives `(-operand + $0F38) >> 2` with facing `^ 8` (backwards). `$0F38` is one global phase,
stepped once per frame before the actors by the table `$8FB041` = `03 02 00 01` (index = old value), so it runs
3, 1, 2, 0. With operand 6 the walk advances 2, 1, 2, 1 pixels: 1.5 px per PAL frame. Opcode `$41` (`$D086AE`, the
stand scripts run it every frame) calls the mover with distance 0 when the cell under the actor has bit 13 set.

## Control (`$8FCBB3`)

Prologue for every actor:

- `$0EB8` = `+$10`, then `+$10 &= ~$0800`; `$0EBA` = `+$12`, then `+$12 &= ~7`.
- `+$64` (max step) = 5, or 0 when `+$12` bit 12 is set.
- `+$2A` = 0 (dead) sets `+$2E` = 0. Otherwise, unless `+$16 & $18`, the charge `+$2E` grows by record `+$2E` up
  to `$0400` (`$0B47` = `$0F` when the controlled actor reaches it).
- The boy or dog that is not controlled charges further up to `$8FDD5D[$0B0B/$0B0F]`, but only from `$0400` on.
- `$0EB8 & $40` ends the routine.
- `+$14 &= ~$0400`; `+$80` (partner) is cleared when the partner's `+$16 & $10` is clear.
- `+$6C >= 0` (carried) goes to `$8FCCCA`.
- `+$10 & $21` (held by a script) keeps the stand script (`$90828E`). The NPCs of map 70 and the dog take this path.
- Otherwise `JMP ($8FCB75,X)` with X = record `+$03`; the record pointer is `+$60` in bank `$8E` (below `$2000`
  WRAM: boy `$0A26`; above it ROM).

Type 4 (`$8FCFF3`) with the actor equal to `$0F44` goes to the player routine `$8FCD1D` (the dog as player uses
`$8FCE61`):

1. DP `$10` = `$1466`; `$1466` = `(rng & $7FF) + $4B0 + carry` (`$8FB23E`). The RNG `$80859B` runs once per frame
   here, carry in = 1 (from `CPY $0F44`).
2. Charging (`$0EBA` bit 11 with the attack button held) adds `$0A54 - 3` to `$4EB7`, capped at `$0A52`.
3. Facing `+$22` = `$8FCB93[pad]` (`$8FCBA3` when `+$14 & $C000`), pad = `$0105 & $0F` (up 8, down 4, left 2,
   right 1). Facings run 0 up, 2 up-right, 4 right, ... 14 up-left.
4. `$0104` is the latch of new presses (NMI `$80847A`: `$0104 = held & ~(prev ^ $0104)`, taken with `TRB`).
   Y (`$4000`) asks for the boy's ring menu (`$05A7` = `$4E89`, `$05A9 |= 2`), X (`$40`) for the dog's.
5. The attack button `$0B25` (B by default):
   - `$8FAB9E` searches the chain for an actor with `+$68` bit 6 in the box at `pos + ($8FAC14, $8FAC24)[facing]`
     (unsigned distance < `$21`, same level). On a hit it starts its talk script (`$8CD232`) and goes idle.
   - Otherwise the neighbour cell (`+$62` plus `$8FC338[facing]`: up, right for the three right facings, down, left
     for the rest) is read. If its word has bit 15, the button trigger (`$8FAC35`) fires, and unless the cell's
     bits 8-11 are 9 the routine continues normally. Without bit 15, or with 9, it attacks (`$8FCE31`). When `$23BF`
     is set, the attack becomes a plain d-pad check.
6. With a direction latched: the run button `$0B23` (A) runs, otherwise the boy walks.
7. Without a direction it idles (`$8FCE1E`). With `$1462` = 0 it stands. Otherwise `$1466` = DP `$10` - 1; at 0 it
   picks an idle animation (`$1468` = `(rng | $FFF0) + 1`, negative selects `$1462`, otherwise `$1464`). Below 0 it
   keeps that animation, above 0 it stands. While walking `$1466` is re-rolled every frame, so the idle countdown is
   1200 to 3247 frames after the last step.

Scripts (`$908124`): walk = record `+$34`, stand `+$32`, run `+$36` (stand when `+$64` is 0). An entry in bank `$C4` is
`ptr:16, bank:8, flags:8`:

- flags bit 7: eight directions, entry + 2 * facing;
- flags bit 6: four directions, entry + `$90815B[facing]`.

The script is only restarted (`$90817B`: cursor = loop mark = ptr, `+$0E` = 0, bank, wait 1) when ptr and bank
differ from the loop mark `+$03` and `+$02`. Running (`$9082A8`) needs `$2262` bit 1, which is clear on map 70, so A
plus a direction walks there. When running, `+$2E` drains: halved minus 1, or minus 4 once running. At 0 the run
button is taken from the latch.

## Mover (`$8FAD02`)

Input: distance (clamped to `+$64`, unsigned), facing.

1. Delta by facing (`JMP ($8FAEC9,X)`): `(0,-d) (d,-d) (d,0) (d,d) (0,d) (-d,d) (-d,0) (-d,-d)`.
2. If `+$12` bit 2 is clear and the cell under the actor (`+$3C`) has bit 13, its nibble acts (`$8FAED9`):
   - 1 and 2: stairs across the direction, only when `(x ^ y) & 4`. With dx != 0 it tries `(x, y -+ 2)` first, then
     `(x + dx, y)`.
   - 8-F: currents: `dy-2`, `dx+1 dy-1`, `dx+2`, `dx+1 dy+1`, `dx-1 dy-1`, `dx-2`, `dx-1 dy+1`, `dy+2`.
3. Zero delta with a non-zero distance counts as blocked. Otherwise try `(x+dx, y+dy)`.
4. Blocked, and neither `+$16` bit 0 nor `+$12` bit 2 set: slide.
   - Vertical move: `(x+dy, y+dy)`, then `(x-dy, y+dy)`.
   - Horizontal: `(x+dx, y-dx)`, then `(x+dx, y+dx)`.
   - Diagonal: `(x+dx, y)`, then `(x, y+dy)`.
   - Last, one pixel `(x + sign dx, y + sign dy)`. `$8FAE9B` gets the sign with `XBA/ORA/DEC/BMI/TDC`, using D = 0.
   - A slide sets `+$12` bit 1. All tries failing sets bit 0 (blocked, `$8FAEBF`) and the position stays.
5. Commit (`$8FC279`):
   - Sets `+$18` (level of the target), `+$1A`, `+$1C` and `+$62` = `row << 8 | col`.
   - Inside the map it also sets `+$3A` = `(row * width + col) * 2` and `+$3C` = the cell word.
   - Then the attached actors: `+$6A`, `+$6C`, `+$98` >= 0 call `$8FA784`.

The carries in the slide tries come from the failed try (carry clear), so `ADC` there is a plain add.

### Target test (`$8FAEF9`)

Level `$44` starts as `+$18`.

- `+$10` bit 11 (no collision): take the level from the cell (`$8FA8C5`) and accept.
- Neither bit 10 nor bit 7: the full test.
  1. Cell word at the target (`$90981A`).
  2. Level check (`$8FA8F7`).
  3. Shape check (`$909566`).
  4. Actors (`$8FB41E`).
- Bit 10: only the bounds `$0F4A-$0F50` (`$90954A`), then like bit 11.
- Bit 7 alone: as the full test, without actors.

### Cell word (record word 2)

| Bits | Meaning |
|---|---|
| 0-3 | shape nibble (0 free, F solid; 1-E partial shapes, or with bit 13 stairs and currents) |
| 4-5 | level |
| 6 | level-free: the level check passes and the actor takes the target level |
| 8-11 | with bit 8 set: 3 blocks monsters (actors below `$4E89`), 5 blocks the dog, 7 blocks boy and dog |
| 12 | in front: sprite priority (read by `$8FC708` as `+$3C`, see [sprites.md](sprites.md)) |
| 13 | stairs or current (mover table `$8FAED9`); its shape is always `$909E78` = 0 |
| 14 | step trigger |
| 15 | button trigger (B in front) |

Level check `$8FA8F7`:

- Bit 13 or 6 in the cell: bit 6 clears `$44` bit 6, otherwise `$44` = level | `$40`. Passes.
- Else `(cell ^ $44) & $40` (the actor stands on a level-free cell): take the cell's level. Passes.
- Else it passes only if the levels match.

Blocking nibble of a cell for an actor (`$909DED`):

1. The bits 8-11 rule above returns `$F` for the matching actors.
2. Cell bit 6: the nibble if the level matches, otherwise 0.
3. Level difference `(cell - $44) & $30`:
   - 0: the nibble (bit 13: `$909E78[nibble]`, which is 0);
   - `$10`: `$F` (bit 13 cells: the ramp table);
   - `$20`: `$F`;
   - `$30`: `$F`, unless `$44` has bit 6, then as for the same level.

Shape check `$909566`:

- The target must lie in `$0F4C <= y < $0F50` and `$0F4A <= x < $0F4E` (signed compares).
- Foot probe: `py = y - 3`, cell row `py >> 4`, left column `(x >> 3) - 1 & $FE` (byte offset, i.e.
  `(x - 8) >> 4`), right column next to it.
- `row = (py & 15) + 6`, `col = ((x - 8) & 15) + 16`.
- For the left cell with blocking nibble n:
  - `from[n][row] >= col` skips to the next row (also skipping the right cell);
  - `to[n][row] >= col` blocks.
- For the right cell the same with both table values + 16 (no skip).
- Then `row -= 16`, the grid offset moves one row down (`+ $0F48` = width * 2), and the loop repeats while
  `row >= 0`.
- The tables are `$9097DA[n]` (from) and `$9097FA[n]` (to), 22 bytes each, in bank `$90`.
- For F (`$96FE`/`$97C4`) the foot is 15 pixels wide (x - 7 to x + 7) and reaches 3 pixels above and below y, with
  rounded corners in the first and last two rows.

### Actors (`$8FB41E`)

Radius = record `+$0D` (boy 8, the map 70 NPCs 8); radius 0 never collides. The boy and the dog test against the
chain actors below `$4E89`. Others test against the dog (when `$4F61` is set) and the boy.

A hit needs all of these:

- `2*|dy| < r1 + r2` and `|dx| < r1 + r2` at the target;
- `|dz| < $230` (height `+$1E`);
- matching level, or bit 6 on either side;
- the mover is not already overlapping at its current position (then it may move on).

A hit blocks and runs `$8FB4DD`, which only does something when either side has `+$16 & $C000` (dash/attack).

## Triggers

Both lists are in the map's script data:

- Step list: 24-bit pointer `$1066`, length in bytes `$1064`.
- Button list: pointer `$106B`, length `$1069`.

Entries are `y0, x0, y1, x1, script:16`. A trigger fires when `y0 <= cy < y1` and `x0 <= cx < x1`, compared as
bytes. The cell is `(x >> 4) + $0F88`, `(y >> 4) + $0F8A`.

- Step triggers (`$8FAC62`, called after the actor loop when the controlled actor's `+$3C` has bit 14): the same
  script as in the previous frame (`$2429`) does not fire again; a cell without bit 14 resets `$2429` to `$FFFF`.
- Button triggers (`$8FAC35`) test the point 16 pixels in front (`$8FC394`: up, right, down, left as for the
  neighbour cell).
- Both start the script with `$8CD241`.

On map 70 the bazooka container is the button trigger `$0AA4` (B at (518, 217), slice frame 19275; the event
script cursor reads `$9CC965` from the next frame). A step trigger `$0A9B` lies in the corridor below the pad
(y 416).

## Camera (`$909E98`)

The target `$BF/$C1` (top left) follows the controlled actor (`$0F44`) and a second one (`$143C`) unless a script
sets `$242B/$242D` (bit 15 clear).

1. Follow (`$909FCE`): `x - $240F` becomes the new left edge when it is smaller; `x + $2411 - $100` becomes the new
   left edge when it is not smaller. The second sum keeps the carry of the first.
2. The same for y with `$2413`, `$2415` and `$E0`.
3. `$0F86` bit 14 caps y at `$0617 - $60`.
4. Clamp to `$23E9..$23ED-$100` and `$23EB..$23EF-$E0`.
5. Speed: `$242F >> 4` px per frame plus a fraction accumulated in `$0F3A` (the parallax code reads the same
   word). The step from the old target is limited to that speed.
6. `$59` = `clamp(target + $C5, 0, $08F6)`, `$5B` the same with `$C7`/`$08F8`.

On map 70 the dead zone is 72..184 pixels horizontally and 104..168 vertically, at 8 px per frame. The map window
is 784 x 816 (`$08F6` = 528, `$08F8` = 592). The camera bounds are not reached in the area playable before the
container (the corridor ends at a closed passage at y 428); the poke runs reach both clamps.

## HUD figure (`$8FC5CD`)

Drawn when `$0B77` != 0, `$0B29` bit 0 is set and `$2261` bit 1 is clear:

- metasprite = boy `+$6E/+$70`;
- x = `(col - 2) * 8`, y = `row * 8` with the low byte minus `$011E` (8-bit `SBC`, carry set);
- col/row are the words at `+$8E` (`$051D/$051F`);
- attribute `+$0C | $30`, mask `$CE`.

The dog's figure follows when `$2261` bit 0 is clear.

## Open

- Running, the attack (`$9082D8`), the charged attack, carried actors (`$8FA784`, `$8FCCCA`), the effect list
  `$6387`, `$8FC185`/`$8FC150` (`+$12` bits 3 and 6) and the AI of other control types are not traced.
- The carry into the RNG for the idle pick (`$8FCE40`) depends on the path through `$8FCD1D`; re-evermore
  assumes 0 (not verified).
- Script steering: `$8F9BC6` (actors with `+$6C >= 0`), `$8FA784` (control block progress after a step) and the
  partner AI `$8FCFFB` (dog follow, control block `+$98`) work on the control blocks `$3BC9+X` (flags `$3C12+X`,
  target `$3C1C/$3C1E+X`); only their call sites are traced.
- The RNG is also called by other code (4 to 8 calls per frame on map 70), so the idle countdown after walking is
  only reproducible with the RNG state of the original.
