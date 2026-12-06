# Save files (SRAM)

Europe ROM (SHA1 `ae17166919fdfdf26cc5771f83cfd19eaf71806c`). Everything below was read from the game's code and
checked in Mesen 2: the game's own save routine wrote a slot that `soe/save.py` parses, and a file written by
re-evermore (`engine/save/sram.cpp`) was listed and loaded by the game.

## Layout

The cartridge has 8 KiB of battery RAM at `$30:6000-$30:7FFF`. File offset 0 of a `.srm` is `$306000`.

| SRAM      | Size    | Meaning |
|-----------|---------|---------|
| `$306000` | 1       | sound option, 0 or 1 (see below) |
| `$306001` | 1       | last used slot * 2 |
| `$306002` | `0x331` | slot 0 |
| `$306333` | `0x331` | slot 1 |
| `$306664` | `0x331` | slot 2 |
| `$306995` | `0x331` | slot 3 |
| `$306CC6` | rest    | unused (zero in the saves checked) |

The four slot bases come from the word table at `$C5:0000` (`02 60 33 63 64 66 95 69`).

### `$306000`, sound option

- Read at the title (`$808C2E`), used as an index into the byte table `$C5:0008` (`32 00`). The byte goes to the
  sound driver as command `$16` in Y (`JSL $8C84F1`, A = `$16`).
- Toggled with Select in the options menu (`$8D9E5C`: `LDA $306000 / EOR #1 / STA $306000`), and sent to the driver
  the same way. `$8D9F23` picks the menu graphic from it.
- At boot (`$808B6C`) the game puts `$306001 & 7` into `$0B3B` and calls `$8DC663`, which checks all four slots and
  returns the mask of valid ones. If no slot is valid it sets `$306000 = 1` and bit 2 of `$7E:22EA`.

Which value means stereo and which means mono was not checked.

### `$306001`, last used slot

Written as slot * 2 by the load menu (`$8DCB9E`) and by the save menu (`$8DD125`). The title's load menu starts
with the cursor on this slot.

## Slot

| Offset  | Size    | Contents |
|---------|---------|----------|
| `0x000` | 2       | checksum (little endian) |
| `0x002` | `0x32F` | data (815 bytes), covered by the checksum |

A slot is valid when the stored checksum equals the computed one. `$8DC663` checks the four slots (bases
`$6002 + n * 0x331`, computed there rather than read from `$C5:0000`) and returns bit n set for each valid slot n, also
kept in `$0B39`. An all-zero slot computes to `$C5BF`, so a cleared SRAM has no valid slot.

### Checksum (`$8DB22F`)

```
a = 0x16FF, carry = 0
for each data byte b (815 bytes, Y counts down from 0x32F):
    if not the first byte:  carry = a >> 15;  a = (a << 1) & 0xFFFF      ; 16-bit ASL
    s = (a & 0xFF) + b + carry                                          ; 8-bit ADC
    a = (a & 0xFF00) | (s & 0xFF);  carry = s >> 8
checksum = a
```

The carry out of each ADC is not used, because the next ASL overwrites it. The carry out of the ASL goes into the
next ADC. Implementations: `soe/save.py checksum()` and re-evermore `save_checksum()`.

### Data

The data is written by `$8DAF89` (X = slot base in `$2E`, bank `$30` in `$30`, location string pointer in
`$22/$24`) and read back by `$8DB2B1` (slot index * 2 in `$0B3B`). The save routine runs with DB = `$30`, so sources
below `$2000` are read through the WRAM mirror in bank `$30`. Sources like `$4F29` are not mirrored there and read
open bus, so the game stores whatever the bus holds.

| Offset  | Size   | Source |
|---------|--------|--------|
| `0x002` | `0x24` | location string, passed by the caller of the save menu (not read back on load) |
| `0x026` | `0x24` | boy's name, `$7E:2210` |
| `0x04A` | `0x24` | dog's name, `$7E:2234` |
| `0x06E` | 2      | `$7E:4EB3` |
| `0x070` | `0x18` | `$7E:4ECF-$7E:4EE6` (12 words, boy entity +0x46) |
| `0x088` | 6      | `$7E:4F23`, `$4F25`, `$4F27` |
| `0x08E` | 2      | `$0A35` |
| `0x090` | `0x0B` | `$0A3F`, `$0A41`, `$0A43`, `$0A45`, `$0A47`, `$0A49` (byte), `$0A4A` |
| `0x09D` | 4      | `$0A50`, `$0A52` |
| `0x0A1` | `0x0E` | `$4F29-$4F35` (open bus in bank `$30`) |
| `0x0AF` | 2      | `$7E:4F61` |
| `0x0B1` | `0x18` | `$7E:4F7D-$7E:4F94` (12 words, dog entity +0x46) |
| `0x0C9` | 6      | `$7E:4FD1`, `$4FD3`, `$4FD5` |
| `0x0CF` | 2      | `$0A7F` |
| `0x0D1` | `0x0B` | `$0A89`, `$0A8B`, `$0A8D`, `$0A8F`, `$0A91`, `$0A93` (byte), `$0A94` |
| `0x0DE` | 4      | `$0A9A`, `$0A9C` |
| `0x0E2` | `0x0E` | `$4FD7-$4FE3` (open bus in bank `$30`) |
| `0x0F0` | `0x65` | `$0ABA-$0B1E` |
| `0x155` | `0xA2` | `$7E:2F52-$7E:2FF3` |
| `0x1F7` | `0x92` | `$7E:2258-$7E:22E9` |
| `0x289` | `0x5C` | `$7E:22FF-$7E:235A` |
| `0x2E5` | `0x2C` | `$7E:2361-$7E:238C` |
| `0x311` | `0x20` | `$7E:2513-$7E:2532` |

The three strings are copied with `$80B148` up to and including the terminating 0. Bytes after the 0 keep their old
value. The same applies on load: loading a dog named "Fido" over the default "The Dog" leaves `Fido\0og\0` at
`$7E:2234`. A name can be at most 35 bytes plus the 0 to fit its field. The name entry screen allows 16.

The load routine also rebuilds values that are not stored (for example from `$0A50` and `$0A9A` through the tables at
`$8C:8F62` and `$8C:908E`).

## Verification

1. `python -m soe.save make-save <out> --state <savestate> --slot 1` loads a savestate on map 70 (names Boy and The
   Dog). It then lets the game run `$8DAF89` through a small stub, the same way the save menu does after "Save Game"
   (`$8DD120`). `python -m soe.save info <out>/sram.bin` reports slot 1 valid (stored `$35F3`, computed `$35F3`) and
   the three other slots empty. Every field in the table above matches the WRAM dump taken at the same moment.
2. re-evermore copied that slot to slot 2 with the names "Rex" and "Fido" and the location "Engine", then wrote the
   checksum and `$306001 = 4`. `python -m soe.save run-sram <out> --sram ours.srm --input
   2153:start,2154:start,2320:b,2321:b,2420:b,2421:b --dump 3000 --last 3000` shows:
   - the title's load menu with "New Game", "Empty", "Empty", "Engine / Rex" and "Empty", cursor on the third slot;
   - "Load this game?" with Rex and Fido;
   - at frame 3000, the map with `$7E:2210 = "Rex"` and `$7E:2234 = "Fido"`.

## Title with a valid save

At boot (`$808B6C`) the game calls `$8DC663`. If any slot is valid, START on the title goes to `$808C2A`
instead of the name entry (`$808C02`). That path builds the same base screen (`$808CAD`), sends the sound
option, then builds the load menu (`$8DC6B1`), starts the music, fades in and runs `$8DCA9D`.

- Lines: "New Game" and the four slots. Empty slots read "Empty". A valid slot shows its location, the boy's
  name, LV (slot +`$09D`), Exp (+`$09A`, 3 bytes) and HP (+`$06E`). Layout details are in docs/text.md.
- Cursor `$0B3B`: -1 for "New Game", otherwise slot * 2. It starts at `$306001 & 7`, which `$808B73` copies
  at boot. Up and left go one line back, down and right one line forward, with wrap over all five lines,
  including empty slots. Key repeat is `$808838` with mask `$9F00`, and each move plays sound `03`. The chosen
  line gets the highlighted border (`$8DCBF1` / `$8CBA8C`), and the old one gets the normal border back
  (`$8DCC13`).
- B (sound `12`):
  - on "New Game": fade out (`$8EE53B`), clear the map mirror (`$8CB3B2`), build the name entry (`$8D8000`) on
    the menu's base screen (the menu's text colors stay) and enter the boy's name (`$8D824F`);
  - on an empty slot: mosaic flash (`$8CBF53`) and back to the loop;
  - on a valid slot: fade out and show "Load this game?" (`$8DD628`), Yes/No in `$8DDBCC`. Yes stores the slot
    in `$306001` and returns with carry set. The title code then calls `$8EE563` and `$8EE08B` and jumps to
    `$8DB249`. No rebuilds the menu. (Which of these calls `$8DB2B1`, the routine that reads the slot back, was
    not traced.)

Timing measured in Mesen (power-on with zeroed RAM; START pressed in frames 2153-2154):
- the menu builds in frames 2172-2181 in forced blank and fades in from frame 2267;
- a button polled in frame F changes the screen in frame F+2 (the border goes through the mirror and the NMI
  DMA), and the mosaic in frame F+1 (direct register writes);
- after B on "New Game" in frame F, brightness goes 14..1 in frames F+4..F+17, forced blank follows in F+18,
  and the name entry fades in 15 frames later. B on a valid slot fades out the same way, and "Load this game?"
  builds from frame F+18.

re-evermore `engine/scene/load_menu.cpp` reproduces the menu frame by frame (registers, CGRAM, OAM, VRAM),
including the name entry after "New Game".

## "Load this game?"

`$8DD628` (title text `$C5:2200` passed by `$8DCB64`) builds nine windows and one border (column 1, row 4, 17x22
tiles) on the menu screen. The window layout, read from the WRAM structs:

| Window | Map row, col | Tiles | VRAM word | Contents |
|---|---|---|---|---|
| `$046D` | 1, 2 | 18x3 | `$1230` | "Load this game?", top line 7 |
| `$0499` | 5, 2 | 15x2 | `$13E0` | boy's name (slot +`$026`) |
| `$034D` | 7, 5 | 4x5 | `$0C00` | `$C5:223A` "Lv:/Exp:/HP:" |
| `$0379` | 7, 9 | 8x5 | `$0CA0` | right-aligned: LV (+`$09D`), Exp (+`$09A`, 3 bytes), HP (+`$06E`) |
| `$0435` | 7, 24 | 5x6 | `$1140` | `$C5:2247` "Yes/No", line gap 8 |
| `$04C5` | 12, 2 | 15x2 | `$14D0` | dog's name (+`$04A`) |
| `$03A5` | 14, 5 | 4x5 | `$0DE0` | "Lv:/Exp:/HP:" |
| `$03DD` | 14, 9 | 8x5 | `$0E80` | right-aligned: LV (+`$0DE`), Exp (+`$0DB`, 3 bytes), HP (+`$0AF`) |
| `$0409` | 19, 9 | 8x6 | `$0FC0` | right-aligned: the four currencies (+`$0FC`, `$0FF`, `$102`, `$105`, 3 bytes each) |

Space is 3 except in the title (4). Numbers are formatted by `$80B21F`; the lines are separated by direct
`$8CA761` calls with `0A`.

`$8DDBCC` loads OBJ palettes `$90:AA70`, `$AAD0`, `$AD10` into rows 0-2 and the dog's palette (table `$8DDC72`,
indexed by the dog's form at slot +`$2E7`) into row 3. Each frame it draws with `$809032`: the boy's portrait
`$CB:0165` at (`$1A`, `$58`) with attribute `$34`, the dog (table `$8DDCD0`, 3-byte pointers by form) at (`$1A`,
`$8C`) with `$36`, four currency icons `$D1:46CA`, `$46D1`, `$46D8`, `$46DF` at x `$2C`, y `$9A` + 12 each, with
`$32`, and the cursor `$CD:3CBE` at (`$B7`, `$37` or `$4B`) with `$30`. It then reads `$0104 & $CF00` and consumes
it (`$808597`: `TRB $0104`): a direction toggles Yes/No (`$0D0F`, sound 3), B on Yes returns with carry set (sound
`$12`), B on No or Y returns with carry clear.

The slot's map is at +`$111` (`$0ADB`).

Timing in Mesen (B pressed on the slot in frame 2300): forced blank from 2318, palettes rows 0-2 in 2323 and row 3
in 2324, fade-in from brightness 0 in 2323 to 15 in 2338, sprites from 2324. A button polled in frame F acts in F+1
and shows in F+2. After the choice in frame B the screen fades out like the menu (14 in B+4 down to 1 in B+17,
forced blank from B+18). "No" rebuilds the menu (`$8CB3B2`, `$8DC6B1`, without the base screen and music), with
the cursor on the same slot; it fades in 7 frames after the forced blank. "Yes" stores the slot in `$306001`, and
the game loads the map (fade-in about 93 frames after the forced blank in the test run).

re-evermore `engine/scene/load_confirm.cpp` reproduces this screen frame by frame (both paths), with the sprites
drawn through its sprite engine.
