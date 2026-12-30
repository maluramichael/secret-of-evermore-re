# Event scripts

Secret of Evermore drives cutscenes, map transitions, NPC dialogue, shops and story text
with a byte-oriented event script VM. This document covers how scripts are located, the
instruction encoding and the opcode set. The per-entity animation VM in bank `$D0` is a
different interpreter, see [sprites.md](sprites.md).

Address convention: SNES addresses are written `$BBAAAA`. The ROM is HiROM without a copier
header; for the ROM banks used here the file offset is `snes & 0x3FFFFF` (equivalently
`snes & ~0xC00000` for banks `$C0-$FF` and `$80-$BF`).

The resolution rules and opcode names come from the third-party SoEScriptDumper project
(`list-rooms.cpp`, `data.h`). This repo reimplements them in `soe/script.py` and verifies
them against the Europe ROM.

## Status

- Script lookup: verified.
- Instruction lengths: verified. `soe/script.py::instr_len` agrees with SoEScriptDumper on
  all 61018 instructions it decodes from the Europe ROM (address, opcode and length). The
  script walker reproduces its instruction stream exactly (the length dump omits `END`
  instructions; that is the only difference).
- Opcode semantics: names follow SoEScriptDumper. Some opcodes are marked as untraced
  there; they carry a `?` below. Their lengths are still verified, so disassembly stays in
  sync.
- Interpreter (dispatcher, slots, runner, expressions, the opcodes of the title script):
  traced from the code, see "Interpreter" below. re-evermore `engine/script` reimplements it
  and runs the enter script of map 97 tick for tick equal to a Mesen trace (2057 ticks).
- Text references and map warps resolve for every occurrence (756 text opcodes, 525 warps).

## Locating scripts

Map trigger zones (see [maps.md](maps.md)) are 6 bytes: `[y1][x1][y2][x2][scriptid:u16]`.
The last two bytes are a script id, a byte offset into a pointer table, not a pointer.

```
scripts_start          Europe $938000 (file 0x138000), USA $928000
mapscriptptr         = scripts_start + read16(scripts_start)
script address       = script2romaddr(read24(mapscriptptr + scriptid))
map enter script     = script2romaddr(read24(scripts_start + 0x1B + 5 * mapid))
script2romaddr(sa)   = scripts_start + (sa & 0x7FFF) + ((sa & 0xFF8000) << 1)
```

Notes:

- Script pointers are stored in a packed 24-bit form; `script2romaddr` converts them to a
  ROM address relative to `scripts_start`.
- The map list address used by SoEScriptDumper is `$A0FDE5` for Europe (`$9FFDE7` for
  USA). For Europe this is the pointer field of the map pointer table described in
  [maps.md](maps.md).
- The second trigger list of a map (called B-triggers in the tooling) is presumably
  activated by the B button (interaction); the distinction is not verified.

Common pitfall: an earlier hypothesis treated the trigger bytes as a direct pointer into a
"behavior VM" in bank `$CA` with the jump table `$D08000`. That VM is the animation VM
documented in [sprites.md](sprites.md); map triggers do not run it.

## Instruction encoding

Every instruction is `[opcode][operands]`. Operand templates per opcode use these tokens:

| Token | Meaning |
|---|---|
| `B` | 1 byte |
| `W` | 2 bytes, little-endian |
| `T` | 3 bytes (24-bit address) |
| `S` | sub-instruction expression, variable length |

### Expressions (`S`)

An expression is a self-terminating byte chain: bytes are read until one has bit 7 set.
Each byte is one of:

| Byte (bit 7 ignored) | Meaning | Extra bytes |
|---|---|---|
| `$50`, `$51`, `$52`, `$53`, `$2D`, `$2E` | entity reference: boy, dog, player, npc, last entity, attacking entity | 0 |
| `(b & 0x70) == 0x30` | constant `b & 0x0F` | 0 |
| `(b & 0x70) == 0x40` | constant `-16 + (b & 0x0F)` | 0 |
| `(b & 0x70) == 0x60` | constant `0x10 + (b & 0x0F)` | 0 |
| `$01`, `$02`, `$0F-$13` | operator with a 1-byte argument | 1 |
| `$03-$0E` | operator with a 2-byte argument | 2 |
| `$00`, `$14-$2C`, `$54-$5C` | operator without argument | 0 |

The `$60-$6F` constants and the operator semantics are in "Interpreter, expressions" below.
Length reference: `soe/script.py::parse_sub`.

### Special-length opcodes

| Opcode | Encoding |
|---|---|
| `$2E` | one token byte; `$84`, `$88`, `$8D` are followed by 2 bytes, `$92` by 1 byte; an entity reference or final constant ends the instruction; one longer special form exists (see `_end_2e`) |
| `$3F` | a final constant byte or an expression, then 4 bytes |
| `$9E`, `$AC` | three expressions, then expressions until one evaluates to 0 |
| `$AF-$B4` | count byte n, n expressions, then 3, 1, 2, 1, 2, 3 trailing bytes for `$AF`, `$B0`, `$B1`, `$B2`, `$B3`, `$B4` |

### Branches

- `$04`, `$08`, `$09`, `$0A`, `$0B`, `$8E`, `$8F`: the last operand word is a signed
  offset; target = end of instruction + offset.
- `$05`: 1-byte backward skip; target = instruction start + (byte - 256).

## Text and warps

- Story text is inline in the event scripts. Opcodes `$50`, `$51`, `$52`, `$54`, `$7F`
  and `$8C` load text through `address = $928000 + word` in the Europe ROM (`$50` has a
  leading byte, so its word is the second and third operand byte). `$928000` (file
  `0x128000`) is the text pointer table with 3 bytes per entry, so text id = `word / 3`. The
  Europe routine `$8CD0B8` loads bank `$92` and `Y = $8000`; the US value `$91D000` (file
  `0x11D000`) holds tile data in the Europe ROM. Example: map 56 (`$38`)
  contains `SHOW_TEXT` with word `$063F`, which is text id 533. Text format: see
  [text.md](text.md).
- Opcode `$22` CHANGE_MAP: `[x:1][y:1][mapid:u16]`, map id in the low byte (0 to 126).

## Opcode table

Length template as described above; "special" see the section on special-length opcodes.

| Op | Name | Operands |
|---|---|---|
| `$00` | END | |
| `$04` | SKIP | `W` |
| `$05` | SKIP_BACK | `B` |
| `$07` | CALL_ABS24 | `T` |
| `$08` | IF | `S W` |
| `$09` | IF_NOT | `S W` |
| `$0A` | IF_MONEY_GE | `S T W` |
| `$0B` | IF_MONEY_LT | `S T W` |
| `$0C` | SETBIT_2258 | `W S` |
| `$0D` | SETBIT_2834 | `W S` |
| `$0E` | SETBIT_ARG | `B S` |
| `$10` | WRITE_B_2258 | `W S` |
| `$11` | WRITE_B_2834 | `W S` |
| `$14` | WRITE_B_2258b | `W S` |
| `$15` | WRITE_B_2834b | `W S` |
| `$17` | SET_WORD_FAST | `W W` |
| `$18` | WRITE_W_2258 | `W S` |
| `$19` | WRITE_W_2834 | `W S` |
| `$1A` | WRITE_ARG | `B S` |
| `$1B` | SET_TWO | `W W B B` |
| `$1C` | WRITE_W_2258b | `W S` |
| `$1D` | WRITE_W_2834b | `W S` |
| `$1E` | WRITE_ARGb | `B S` |
| `$20` | TELEPORT_BOTH | `B B` |
| `$22` | CHANGE_MAP | `B B W` |
| `$26` | ?VRAM_WRITE | |
| `$27` | FADE_OUT | |
| `$29` | CALL_ABS24b | `T` |
| `$2A` | (unnamed) | `S` |
| `$2B` | (unnamed) | `S` |
| `$2C` | ?CALLER_INFO | `B` |
| `$2D` | ?CALLER_ALT | `B` |
| `$2E` | WAIT_DEST | special |
| `$30` | SFX | `B` |
| `$31` | SFX2 | `B` |
| `$32` | SFX3 | length not in the table |
| `$33` | MUSIC | `B` |
| `$38` | YIELD | |
| `$39` | SLEEP_SUB | `B` |
| `$3A` | YIELD2 | |
| `$3B` | SLEEP_SUBb | `S` |
| `$3C` | LOAD_NPC | `W W B B` |
| `$3D` | SET_NPC_TALK | `S W` |
| `$3F` | SET_NPC_SCRIPT | special |
| `$42` | TP_ENT_BYTE | `S W` |
| `$43` | TP_ENT_SUB | `S S S` |
| `$44-$47` | MSGBOX | `B B B B B` |
| `$48-$4B` | MSGBOX_DEF | |
| `$4D` | NOP | |
| `$4E` | ATTACH_ENT | `S` |
| `$50` | SHOW_TEXT_UNWIN | `B W` |
| `$51` | SHOW_TEXT | `W` |
| `$52` | SHOW_TEXT_UNWIN2 | `W` |
| `$54` | CLEAR_TEXT_VRAM | `B` |
| `$55` | CLEAR_TEXT | |
| `$58` | FADEIN_VOL | |
| `$59` | FADEOUT_VOL | |
| `$5A` | ?MSG_TIMER | |
| `$5B` | ?MSG_TIMER2 | |
| `$5C` | SET_OBJ_STATE | `S S` |
| `$5D` | UNLOAD_OBJ_IF | `S W` |
| `$62` | ?COPY_DATA | `B W W` |
| `$63` | ALCHEMY_SCREEN | |
| `$6C` | ?ENT_OP | `S B B` |
| `$6D` | WALK_REL | `S S S` |
| `$6E` | WALK_REL_BYTE | `S B B` |
| `$6F` | WALK_REL_SUB | `S S S` |
| `$70` | FACE_ENT | `S S` |
| `$71` | FACE_EACH | `S S` |
| `$73` | WALK_ABS | `S S S` |
| `$74` | FACE_N | `S` |
| `$75` | FACE_S | `S` |
| `$76` | FACE_W | `S` |
| `$77` | FACE_E | `S` |
| `$78` | SET_SPRITE | `S W S` |
| `$79` | SET_SPRITE2 | `S W S` |
| `$7A` | WRITE_DEREF | `S S` |
| `$7C` | GIVE_MONEY | `S T` |
| `$7D` | TAKE_MONEY | `S T` |
| `$7E` | EXCHANGE_MONEY | `S S S S` |
| `$7F` | NAME_INPUT | `W` |
| `$80` | UNHIDE_TEXT | |
| `$81` | HIDE_TEXT | |
| `$82` | ?LAYERS | |
| `$83` | UPD_LAYERS | |
| `$84` | GIVE_MONEY_SUB | `S S` |
| `$85` | TAKE_MONEY_SUB | `S S` |
| `$86` | ?AUDIO_VOL | `S` |
| `$87` | ?AUDIO_SPD | `S` |
| `$88` | SHOP_CLEAR | |
| `$89` | SHOP_ADD | `S S` |
| `$8A` | SHOP_MOVE | `S` |
| `$8C` | SAVE_MENU | `W` |
| `$8D` | SCREEN_SHAKE | `B` |
| `$8E` | IF_MONEY_GE_SUB | `S S W` |
| `$8F` | IF_MONEY_LT_SUB | `S S W` |
| `$91` | SET_BRIGHTNESS | `S` |
| `$92-$95` | DAMAGE | `S S` |
| `$96` | TP_SCREENS | `S S` |
| `$97` | ?OP_7SUB | `S S S S S S S` |
| `$98` | SWITCH_CHAR | `S` |
| `$99` | MODE7_MAP | `S S S S S S` |
| `$9A` | SET_FONT | `S` |
| `$9B` | ?DEALLOC | `S` |
| `$9C` | ?DEC_SCRIPTS | `S` |
| `$9D` | WALK_ABS_BARRIER | `S S S` |
| `$9E` | CAST_SPELL | special |
| `$9F` | CURR_PREP | |
| `$A0` | CURR_SHOW | |
| `$A1` | CURR_HIDE | |
| `$A2` | SPAWN_NPC | `W W S S` |
| `$A3` | CALL_SUB | `B` |
| `$A4` | CALL_16 | `W` |
| `$A5` | CALL_8_NEG | `B` |
| `$A6` | CALL_16_REL | `W` |
| `$A7` | SLEEP | `B` |
| `$A8` | SLEEP16 | `W` |
| `$A9` | ?OP_2SUB | `S S` |
| `$AA` | ?OP_AA | |
| `$AC` | CAST_SPELL_ALIVE | special |
| `$AD` | STORE_2834 | `W W B B` |
| `$AE` | ?MOD_SCRIPT | `B B B B` |
| `$AF` | ?CALL_MULTI | special |
| `$B0` | CALL_MULTI_G8 | special |
| `$B1` | CALL_MULTI_N16 | special |
| `$B2` | CALL_MULTI_R8 | special |
| `$B3` | CALL_MULTI_R16 | special |
| `$B4` | CALL_MULTI_A24 | special |
| `$B5` | ?DRAW_LIGHTNING | `S S S S S S S S` |
| `$B6` | TILE_FLASH | `S S S S` |
| `$B7` | TILE_FLASH_STOP | `S` |
| `$B9` | (unnamed) | `S S S` |
| `$BA` | LOAD_NPC_B | `B B B` |
| `$BB` | (unnamed) | `S S` |
| `$BC-$C1` | ?OP_BC to ?OP_C1 | |
| `$C2` | ?OP_C2 | `B B B` |

Lengths are known for 149 opcodes. `$32` has a name but no length entry (it does not occur
in the decoded instruction stream). Opcodes not listed have no known length; the
disassembler stops when it meets one.

Control-flow summary:

- `$00` ends the script (return).
- `$04`/`$05` unconditional skips.
- `$08`/`$09` conditional skip on an expression; `$0A`/`$0B`/`$8E`/`$8F` conditional skip
  on a money comparison.
- Calls: `$07`, `$29` (absolute 24-bit), `$A3`-`$A6` (sub/global/relative), `$AF`-`$B4`
  (multiple calls).

The names `..._2258` and `..._2834` presumably refer to WRAM bases `$7E2258` and `$7E2834`
used as flag and variable storage. This comes from the names only and is not verified
here (see [memory-map.md](memory-map.md)).

## Interpreter

Traced from the Europe ROM (bank `$8C`). Verified by re-evermore `tests/test_script.cpp`: the enter script
of map 97 (title scene, `$93E48C`) runs in the reimplementation with the same script variables, flags
`$488-$4DF`, camera and slot state as a Mesen trace in every one of its 2057 main-loop passes, and ends in
the same pass (trace: `tools/mesen/title_script_trace.lua`, see docs/title.md).

### Main loop and runner

One main-loop pass (`$8EE417`) increments the 32-bit tick counter `$0B19/$0B1B`, then calls the runner
`$8CD3E2` (guarded by `$1438`), later the fade step `$8EE5AE` and, inside `$90983E`, the camera mover
`$909E98`.

The runner walks the slot list `$2F28` (2-byte slot addresses, 0-terminated; `$86` = byte length of the
list). For each entry it sets `$7E` = slot, `$80` = list index and jumps through the state table `$8CD40E`
on slot+3. After the slot it continues at `$80 + 2`; opcodes that change the list adjust `$80`.

Slots: `$28FC + n * $4F`, 20 of them, allocated first-free by `$8CD2FD` (no upper bound check).

| Offset | Meaning |
|---|---|
| +0 | PC, 24 bit |
| +3 | state: 0 free, 2 run, 4 sleep, 6 wait for event bits, 8 wait for `$2429` to change, `$0A` wait for a map object, `$0C` wait for the camera to stop |
| +5/+7 | wake time (state 4, 32 bit) or wait value |
| +9 | event bits (state 6); also read by expression `$54` |
| +B | calling slot (0 = none) |
| +D | entity of the script (expression `$2E`); its field +`$3E` counts the scripts holding it |
| +F..+4E | locals; +F..+22 are copied from the argument words `$0E82-$0E94`, which are then cleared |

States (`$8CD40E`): 2 runs at once. 4 (`$8CD41C`) runs when `$0B19 - wake` is not negative (32-bit).
6 (`$8CD42F`) runs when `+5 & +9` is non-zero and clears those bits in +9. 8 (`$8CD441`) runs when
`$2429 != +5`. `$0A` (`$8CD46B`) runs when `$1080,X == $10D0,X` with X = +5 (target and state of a
section-3 map object, see maps.md). `$0C` (`$8CD44A`) compares the low bytes of `$BF/$C1` with +5/+6: equal
runs, otherwise it stores them and waits another pass.

Running a slot (`$8CD47B`): state = 2, `$82-$84` = PC, then the dispatcher `$8CD48B`:
`LDA [$82]; INC $82; ASL; TAX; JSR ($8CECBE,X)`, repeated while the handler returns with carry set. Carry
clear ends the slot for this pass; the PC goes back to the slot unless `$83` is 0 (END clears it).
`INC $82` is 16-bit and never carries into the bank.

Map enter script (`$8CD27E`): pointer from `$93801B + 5 * map` (3 bytes), slot +D = `$0F44`, appended to the
list. Packed script pointers (`$8CD2FD`): bank = `$93 + (p >> 15)`, address = `(p & $7FFF) | $8000`.

### Control flow and calls

- `$00` END (`$8CD6CA`): state 0, entity reference count -1. With a caller (+B) the caller takes the slot's
  place in the list and runs next in the same pass; otherwise the list closes up.
- `$04` SKIP: target = end of instruction + signed word. `$05` SKIP_BACK: target = instruction start + byte
  - 256. Leaving `$8000-$FFFF` steps the bank (`$8CD833`).
- `$08` IF / `$09` IF_NOT: expression, then the skip word; `$08` jumps when non-zero, `$09` when zero.
- `$07` CALL_ABS24 (`$8CD7E9`): new slot appended to the list (runs later in the same pass), the caller
  continues.
- `$29` CALL_ABS24b (`$8CD7B2`), `$A4` CALL_16 (global script id, `$938000 + id + read16($938000)`), `$A5`,
  `$A6`, `$B3` (relative): the child replaces the caller in the list and runs at once (`$8CD7C3`); END brings
  the caller back. Relative calls (`$8CD750`) add the offset to the opcode address in packed form with a
  fixed high word of `$FFFF` plus carry, so the offset only works as a negative number.
- `$B3` and the other CALL_MULTI forms first read a count byte and that many expressions into `$0E82`
  (`$8CD6FE`).
- `$38`/`$3A` YIELD: carry clear, nothing else. `$39`/`$3B` (expression), `$A7` (byte), `$A8` (word):
  sleep n passes (`$8CD60D`): wake = `$0B19 + n - 1`, state 4; n = 0 continues at once. Because the
  counter is incremented before the runner, SLEEP 1 and SLEEP 2 both resume in the next pass.
- `$2E` WAIT_DEST (`$8CD62D`), one expression, always yields: `>= $2000` waits for an entity; with bit 8 for
  map object `v & $FF` (state `$0A`, only if it is below the object count `$0FB0`); 1 waits for `$2429` to
  change (if it is not negative); 2 waits for the camera to stop (state `$0C`).

### Variables

- `$0C` SETBIT_2258 (`$8CDC27`): word = bit number, byte `$2258 + (n >> 3)`, mask from `$80A87E` (01, 02,
  .. 80) or clear mask `$80A886`, set when the expression is non-zero.
- `$18`/`$19` write the expression as a word to `$2258 + w` / `$2834 + w`; `$1A` to local `+F + b`.
- `$1B` SET_TWO (`$8CDB54`): two words `$2258 + w1`, `$2258 + w2` get byte1 * 8 and byte2 * 8 (tile to
  pixel). `$AE` does the same for two locals.

### Expressions

`$8CEE44` reads bytes until one has bit 7 set (`ASL; ROL $8A`), index = byte & `$7F`, jump through
`$8CF442`. The value lives in `$02` (lo) and `$04` (hi); the result is lo. hi decides whether an lo with
bit 15 counts as negative in comparisons, multiplication and division. `$29` pushes lo, then hi on the
CPU stack; binary operators pop the left operand (hi first, which most of them discard) and take the right
one from `$02/$04`. Index `$00` returns at once without looking at bit 7.

| Index | Meaning | hi afterwards |
|---|---|---|
| `$30-$3F` | constant 0-15 | 0 |
| `$40-$4F` | constant -16..-1 | `$FFFF` |
| `$60-$6F` | constant 16-31 (`$8CEE7F`) | 0 |
| `$01`/`$02` | byte, sign-extended / zero-extended | `$FFFF` / 0 |
| `$03`/`$04` | word | `$FFFF` / 0 |
| `$05`, `$0A`, `$0F` | bit test in `$2258`, `$2834`, locals (bit number word/word/byte) | 0 |
| `$06`, `$0B`, `$10` | signed byte from `$2258+w`, `$2834+w`, local | `$FFFF` (also for positive bytes) |
| `$07`, `$0C`, `$11` | unsigned byte | 0 |
| `$08`, `$0D`, `$12` | word | `$FFFF` |
| `$09`, `$0E`, `$13` | word | 0 |
| `$14` | logical not | unchanged |
| `$15` | bitwise not | unchanged |
| `$16` | negate | `$FFFF` |
| `$17` | multiply (`$8CF24D`): magnitudes, low 16 bits; an operand is negative only with hi != 0 | sign |
| `$18` | divide (`$8CF2C5`): magnitudes, divisor only 8 bits (WRDIV), divide by 0 gives `$FFFF` | sign |
| `$1A`, `$1B` | add, subtract (left - right) | right's hi |
| `$1C`, `$1D` | shift left, right (arithmetic if left hi != 0 and negative); a shift by 0 leaves lo = 0 | left's hi |
| `$1E`-`$21` | `<`, `>`, `<=`, `>=` as 32-bit signed, hi counts only when lo is negative | 0 |
| `$22`, `$23` | `==`, `!=` (16 bit) | 0 |
| `$24`-`$26` | and, or, xor | unchanged |
| `$27`, `$28` | logical or, and | unchanged |
| `$29` | push | |
| `$2A` | random word (`$80859B`) | 0 |
| `$2B` | random below lo: `(rand * lo) >> 16` (`$8CF097`) | 0 |
| `$2C` | `$8CAB84` with Y = `$034D` (not traced) | 0 |
| `$2D` | last loaded entity `$0341`; sets its +`$3E` to 1 if it was 0 | 0 |
| `$2E` | slot +D | 0 |
| `$50`-`$53` | boy `$0F40`, dog `$0F42`, controlled character `$0F44`, the other one (`$0F44 ^ $4E89 ^ $4F37`) | 0 |
| `$54` | slot +9 | 0 |
| `$55`, `$56` | word / byte at address lo | `$FFFF` |
| `$57` | controlled character is the dog | 0 |
| `$58`, `$59` | tick counter low / high word | 0 |
| `$5A`, `$5B` | menu results (`$8E9FA8`, `$8E9EBE`, not traced) | 0 |
| `$5C` | entity alive: +`$2A` > +`$76` | 0 |
| `$19`, `$2F`, `$5D-$5F` | endless loop (`$8CF440`) | |

The random generator `$80859B` rotates and adds four words `$0133/$0135/$0137/$0139` with carry; with
the oracle setup it is also called one to four times per pass by code outside the script VM, so the VM
alone cannot reproduce it (title.md, "Lightning and random numbers").

### Opcodes outside the VM (title script)

| Op | Handler | Effect |
|---|---|---|
| `$26` | `$8CE007` | if the screen is off or black: camera to the target (`$9094B0`, clamped to the map rectangle `$23E9-$23EF`), brightness 0; then fade to 15 (`$0B83 = $800F`, `$0B8B = 15`) |
| `$27` FADE_OUT | `$8CDFF9` | `$0B83 = $8000`, `$0B8B = 15` |
| `$30`/`$31`/`$33` | | sound effect / music (byte) |
| `$5C` SET_OBJ_STATE | `$8CE1CC` | map object X = expr1 to target expr2 (`$90A372`); immediate with bit 15 or a forced-blank screen |
| `$83` UPD_LAYERS | `$8CE648` | TM/TS/CGADSUB/CGWSEL from `$0F82-$0F85`; `$0B29` = flag `$497` |
| `$AB` | `$8CECB2` | soft reset (`JML $8084C9`), the end of the demo; no arguments, nothing after it runs |
| `$2A`, `$43`, `$78`, `$97`, `$9B`, `$B5`, `$BA`, `$C0` | | entities, colour fade (`$97`), lightning (`$B5`); all continue (carry set) in the title script |

### Opcodes of the intro (maps 49, 2, 50)

Traced for re-evermore's intro scene (engine/scene/intro, engine/script; trace tools/mesen/intro_trace.lua). "Waits"
means the handler itself runs frames (frame wait `$80858C`, screen off `$8085D8` = wait, `$0106 = $8F`, wait) or
main-loop passes (`$8EE3EF` with the runner locked by `$1438`); the slot resumes after the opcode.

| Op | Handler | Effect |
|---|---|---|
| `$20` TELEPORT_BOTH | `$8CDFD9` | boy and dog (`$0F44`/`$0F46` holders) to x*8, y*8 (`$8FB3E5`) |
| `$22` CHANGE_MAP | `$8CDF5A` | x, y (tiles), map word: runner restarts the list (`$80 = $FFFE`, `$83 = 0`); screen off; all slots freed (`$8CD2CE`); `$0ADB` = map; loader `$908E95`; figures reset (`$8FB33F`), boy and dog to x*8, y*8; map script (`$8CD27E`). The loader ends mid-frame and the rest of that pass runs past the next NMI |
| `$26` | `$8CE007` | see above; screen off first only if not already forced blank |
| `$2A` | `$8CDF50` | expr = figure: control block `+$6A` freed (`$8F98AF`), `+$10` bit 5 set (`$8FCD0D`) |
| `$2B` | `$8CDEFA` | expr = figure: motion `+$6C` stopped (`$8FA893`: a slot waiting on it gets `$3C1A` ORed into its `+$09`, block freed, `+$14` bit 11 off), `+$10 &= $DFDE`, `+$12 &= $FCFF`, `+$78 = 0`; boy or dog with `+$98 >= 0`: follow block reset (`$8F98E8`, `$8FA6D4`) |
| `$30`/`$31` SFX | `$8CDA90` | APU command `$30` with `$243B` (then 0), then if the word at `$8C8700` + byte is not negative: `$0E51` = its low byte, APU command `$04` with it (`$8C8662`) |
| `$33` MUSIC | `$8CDABF` | APU commands `$1A`, `$2A` (`$A0`), `$2C`, then the song upload `$8C85E7` (song = word at `$8C87E0` + byte, `$0E4D` = song + 1) with NMI off; waits for the upload |
| `$3F` SET_NPC_SCRIPT | `$8CE161` | expr, word1, word2. expr >= `$2000` (figure): `+$68` = word1, `+$66` = word2, with word1 bit 10 a script for the figure starts at once (`$8CD232`). Else NPC n: `$0EA4[n-1]` = word1, `$0EAE[n-1]` = word2 or `$FFFF` when word1 is 0 |
| `$42` TP_ENT_BYTE | `$8CE3EF` | expr = figure, x and y bytes (tiles): as `$43` with x*8, y*8 |
| `$43` TP_ENT_SUB | `$8CE40E` | figure, x, y (exprs): nothing if `+$10` bit 3; else placed (`$8FC266`, or with `$23DB >= 0` that level and `$8FC279`), `$23DB = $FFFF` |
| `$47` MSGBOX | `$8CDC79` | window byte (struct `$034D` + n*`$2C`), column, row, width, height: `$0B2B` bit 15, struct fields; clears the window tiles (`$8CB2F2`, waits one frame per full `$800` bytes of width*height*16) and builds it (`$8CB051`) |
| `$51` SHOW_TEXT | `$8CDDF3` | word / 3 = text id; the text engine `$8CA198` runs inside the opcode, one main-loop pass per pause (`$80 nn tt`: ((tt<<8 or nn)>>1) and `$3FFF` passes) and per second glyph in slow mode (`$96`) |
| `$55` CLEAR_TEXT | `$8CDD71` | `$8CB1AC`: waits one frame, `$0B2B &= $7FFF`, struct `+$2A` = 0, window and border on BG3 set to `$03FF` |
| `$58`/`$59` | `$8CE088`/`$8CE075` | volume step `$9B` = `$10`/`$F0`, then one step of `$8C89B7` (also called once per pass): `$9A += $9B`, APU command `$28` with `$9A`; at the top `$FF` and stop; at the bottom APU commands `$1A`, `$1C` (`$8000`), then `$9A` = the APU counter and command `$28` with `$1C` in the high byte |
| `$74`-`$77` | `$8CE2E0`-`$8CE302` | expr = figure: `+$22` = 0 (`$74`), 8 (`$75`), `$0C` (`$76`), 4 (`$77`) |
| `$78` SET_SPRITE | `$8CE4B1` | figure (expr), action word, kind (expr). A hidden figure below `$4E89` (`+$2A` = 0) takes it only with `$23D9` set and `+$10` bit 3 clear; `$23D9` = 0. `+$2E = $0400`, `+$10 = (+$10 or $40) and $DFFE`, `+$12 and= $FCFF`; kind (table `$8CE501`): 2/4 set `+$12` bit 9/8, 6 sets `+$10` bit 13, 8 clears `+$01-$04`, `$0A` sets `+$10` bit 0. Animation entry: action >= 0 from `$C442D2` + action, else from the figure type (`$8E0032` + `+$60` + action and `$7FFF`); `$908124` adds a facing offset (bank word bit 15: 2 * `+$22`, bit 14: table `$90815B`) and restarts the script (`$90817B`) unless it already runs |
| `$80` UNHIDE_TEXT | `$8CE604` | `$0B2B &= $7FFF`; if a message count remains, `$8CC92B` rebuilds the message window |
| `$82` | `$8CE610` | TM/TS/CGADSUB/CGWSEL from `$235B-$235E`; `$0B29` as `$83` |
| `$91` | `$8CE051` | like `$26`, then brightness = expr and 15 at once |
| `$97` | `$8CE8B2` | colour fade: r, g, b add, factor, target colour, first, count (exprs). From the palette buffer `$7E6187` per channel (c*(256-f)+t*f)>>8 (factor 0: copy, >= 256: target, `$90D36F`), then the adds clamped to 0-31 (blue checks only the sign: overflow past `$7FFF` gives 0), into CGRAM (`$8085FA`). A mixed colour costs about 2.4 scanlines, a copied one about 1 (tools/mesen/intro_cost_watch.lua) |
| `$A3` CALL_SUB | `$8CD789` | entry byte*3 of the table at `$938000` + [`$938008`] + [`$938000`]: subscript replacing the caller in the list |
| `$A9` | `$8CEAEB` | expr = figure, expr = value: 0-`$0E` facing `+$22`, else set or clear bits in `+$10`/`+$12`/`+$14` (table `$8CEAF9`) |
| `$BA` LOAD_NPC_B | `$8CE0DA` | type, x, y bytes: figure from the free list `$3DE3` onto the used list `$3DE1` (record from `$8EB55A` + 2*type, `$8FB045`/`$8FB055`: fields from the record in bank `$8E`, level from the collision word of the cell in `$7F:0000`), placed (`$8FC279`), then shown (`$8FC3A4`: with `+$10` bits 4-6 moved to the front of the draw chain `$3DDF`, animation from record + `$32`) and its OBJ palettes requested (`$90CD19`); `$0341` = figure. The map loader resets the lists with `$8FB1DA` |
| `$C0` | `$8CDF0E` | `$2A` for boy and dog |

### Opcodes of the intro (maps 50, 3, 70)

Traced for re-evermore's intro scene up to the end of the map-70 script (trace tools/mesen/intro_trace.lua equal in
all 15755 passes). Control blocks and steering: see [movement.md](movement.md), "Control blocks".

| Op | Handler | Effect |
|---|---|---|
| `$6C`-`$6F`, `$73`, `$9D` walk | `$8CDE11`-`$8CDE8C` | figure (expr, `$8CF08F`), then the target: `$6C`/`$6E` two bytes = absolute tiles * 8 (the "REL" in the names is wrong), `$6D`/`$6F` two exprs * 16 added to the figure's `+$1A`/`+$1C` (relative), `$73`/`$9D` two exprs in pixels. A figure below `$4E89` with `+$2A = 0` does nothing. `$6E`, `$6F`, `$73` go straight (`$8FAA84`), `$6C`, `$6D`, `$9D` along the trail (`$8FAA33`, not traced) |
| `$2E` on a figure | `$8CD636` | figure with a motion block `+$6C` whose `$3C18` is this slot: `$3C1A` = `$10`, slot waits for event bit `$10` (state 6, woken by `$8FA893`); else if `+$10` has bits 8 and 6, not `$2001`, and `+$88` = 0: `+$88` = slot, `+$8A` = `$20`, slot waits for bit `$20` (woken by animation opcode `$53`); else it only yields |
| `$3C` LOAD_NPC | `$8CE0ED` | word = byte offset into `$8EB55A` (not doubled), word = state bits (DP `$08`, bit 15: `$8FDE42`, not traced), x, y bytes; then like `$BA` |
| `$3D` SET_NPC_TALK | `$8CE14C` | figure (expr), word: `+$66` = word, `+$68` = `$40` |
| `$79` SET_SPRITE2 | `$8CE557` | `$78`, then if `+$88` = 0: `+$88` = slot, `+$8A` = `$20`, slot state 6 waiting for `$20`, slot `+$09` = 0; always yields |
| `$8D` SCREEN_SHAKE | `$8CE786` | byte: non-zero `INC $C3`, `$2409 = $240B = 4` (`$90989C`); 0 clears `$C3`, `$C5`, `$C7`, `$C9` (`$909893`). While `$C3` is set, `$9098AA` (in `$90983E` before the camera) draws one random word per pass: `$C5` = high byte of (low byte of the result * (2 * `$2409` + 1)) - `$2409`, `$C7` the same with the high byte of `$0133` and `$240B` (checked against two passes of the original) |
| `$AD` STORE_2834 | `$8CDB3B` | as `$1B` SET_TWO on `$2834` |
| `$B5` | `$8CEC1C` | lightning as in the title (effect type `$1A`, record `$90DB19`), also on map 70 |
| `$BC`/`$BE`/`$C0` | `$8CDF04`/`$8CDF09`/`$8CDF0E` | mask 1/2/3 into `$8CDF1A`: bit 3 the slot's figure (`+$0D`), bit 0 the boy, bit 1 the dog, each held (`$8FCD0D`) |
| `$BD`/`$BF`/`$C1` | `$8CDEAE`/`$8CDEB3`/`$8CDEB8` | mask 1/2/3 into `$8CDEC4`: the same figures released (`$8FCCE2`, like `$2B`) |

Also needed on these maps: animation opcode `$1F` (`$D08381`): wait = byte 2 + (byte 1 * low byte of a random word)
>> 8, the carry into the generator is 1 when the opcode has bit 7. Dropping the weapon (`$2441` negative, `$8F9250`):
the weapon bits of entries 1-13 (`$C5000A`/`$C50026`) cleared, `$235F`, `$2360` = 0, `$23BF` = 1, `$2441` = `$0ABA` = 0.
CHANGE_MAP's `$8FB33F` before the loader: boy and dog get their standing animation (`$0A58`, `$0AA2`) and `$8FB385`
(`+$10 = +$10 & $AFBE | $20`, `+$12 &= $2886`, `+$14 &= $F6DF`, several fields 0, `+$66 = $FFFF`, `+$6A`/`+$6C` blocks
freed), every allocated NPC is freed (`$8FB2CF`, which also frees its `+$6C` block), the effect lists cleared. The loader
sets the movement bounds `$0F4A = $0E`, `$0F4C = 7`, `$0F4E = width - $0E`, `$0F50 = height - 7` (pixels, `$908FDA`).
`$8FC3A4` for a new figure without state bits `$70`: shown at once only with a motion block, `$1072 + 2 < $1078`,
`+$8C` set, or inside the view (`$59`/`$5B`) from -16 to `$10F`; otherwise it stays waiting.

Fade step (`$8EE5AE`): the low byte of `$0B83` is capped at `$0B8B`; while bit 15 of `$0B83` is set and
`$0106` bit 7 is clear, `$0106` moves one step toward the target per pass; at the target `$0B83` = 0.

Camera (`$909E98`): with `$242B >= 0` the camera `$BF/$C1` moves toward (`$242B`, `$242D`) by `$242F >> 4`
pixels per pass, the low nibble accumulating in `$0F3A`; when the remaining distance minus one is below the
step it snaps to the target. `$59/$5B` = camera + shake `$C5/$C7`, clamped to 0..`$08F6/$08F8` (map size
minus 256 x 224). `$2401-$2407` get the view rectangle. Negative `$242B` follows the character (not traced).

Start and leaving the map loop: at the start of a pass (`$8EE3FB`) a new Start press (`$0104` bit 12) sets
flag `$495` when flag `$493` is set. After each pass the map loop (`$8EE514`) returns when flags `$493`, `$494`
and `$495` are all set; on the way out `$8EE563` lowers the brightness one step per frame from its current
value to 1 and `$8085D8` turns the screen off (`$0106 = $8F`).

Variables at power-on that scripts read: flag `$492` is set when the SRAM holds no valid save
(`$808B76` after `$8DC663`); variable `$2DD` (`$2535`) = 1 (`$808D15`, meaning unknown; the title script
tests bits 0 and 1).

## Variables seen in the title scene

From WRAM dumps of the attract sequence on map 97 (docs/title.md): `$2258 + $1D3` (`$7E242B`) is the
camera target x, `$2258 + $1D5` the target y, `$2258 + $1D7` the camera speed in 1/16 pixel per main-loop
pass. The enter script of map 97 sets them with `SET_TWO D3 01 D5 01 ..` and `WRITE_W_2258 D7 01 ..`
and waits in `YIELD2` loops until the camera arrives.

## Other bytecode interpreters

- Animation VM, bank `$D0` (dispatcher `$D080D2`, jump table `$D08000`): per-entity
  animation and movement, documented in [sprites.md](sprites.md).
- The expression evaluator at `$8CEE44` (table `$8CF442`) is part of the event script VM,
  see "Interpreter, expressions".

## Tools

- `soe/script.py`: disassembler (`instr_len`, `parse_sub`, `decode`, opcode tables) with
  text and warp resolution.
- `soe/mapdata.py`: combines trigger zones with collision data.
