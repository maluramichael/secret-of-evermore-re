# Audio: sound engine, BRR samples, SPC ripping

Secret of Evermore uses Square's SPC700 sound driver, commonly called AKAO after
Square's sound programmer Minoru Akao. The community uses the name for the whole
family of Square SNES sound drivers, which went through several revisions. Which
revision SoE uses has not been determined. The Secret of Mana sequence format
(documented on the Super Famicom Development Wiki) is the closest public reference
for a sequence opcode comparison, but it has not been checked against SoE.

Two extraction paths exist:

- `soe/audio.py`: static extraction of instrument samples (BRR) from the ROM to WAV.
- `soe/soundcall.py` + `tools/mesen/spc_rip.lua`: let the game play each area's
  song in the emulator and snapshot the sound chip into standard `.spc` files.

All offsets are Europe file offsets. The audio areas did not move between the US
and Europe releases.

## ROM layout

| Data | File offset | SNES | Status |
|---|---|---|---|
| Song pointer table | `0x19903` | `$C1:9903`, read as `$81:9903` | verified |
| Music sequence and instrument data | `0xAA7BE-0xB8EF1` | `$CA-$CB` | verified |
| BRR sample bank 1 | `0x1A75C-0x1CFFB` | `$C1` | Data Crystal (US); `soe.audio` scans `0x18000-0x1FFFF` |
| BRR sample bank 2 | `0x48000-0x4FA71` | `$C4` | Data Crystal (US) |
| BRR sample bank 3 | `0x58000-0x6FFFF` | `$C5-$C6` | Data Crystal (US) |
| BRR sample bank 4 | `0x78000-0xA9FFF` | `$C7-$CA` | Data Crystal (US) |

### Song pointer table

3 bytes per entry, a 24-bit SNES pointer to the song's sequence data in bank `$8A`.
Entry 0 points to `$8AA874` (file `0xAA874`), inside the music data region. 59
consecutive entries point into bank `$8A`. Data Crystal gives the range as
`0x19903-0x199D7`, which would hold 70 entries, and the area rip has observed song
IDs above 58. Entries past 58 therefore probably exist and point elsewhere. Not
verified.

The music data region also contains 3-byte pointers to the BRR start of every
instrument a song uses. `soe.audio` relies on these references.

## Play-song routine

Traced and disassembled on the Europe ROM. The general play-song routine is at
`$8C8581` (file `0x0C8581`):

```
$8C8581  REP #$30
$8C8586  TAX                 ; new song id arrives in A
$8C8587  BEQ exit            ; id 0: do nothing
$8C8589  AND #$00FF
$8C858C  CMP $0E4D           ; already playing? skip
$8C858F  BEQ exit
$8C8591  STA $0E4D           ; current song := id
$8C8595  LDA $0E4D           ; index = id * 3
$8C8598  ASL A
$8C859A  ADC $0E4D
$8C859D  TAX
$8C859E  LDA $819903,X       ; pointer from the song table
$8C85A3  LDA $819905,X
...      JSL $8C8527 (APU command $0E), JSR $835A, JSL $8C8527 (command $02)
$8C85E6  RTL
```

- WRAM `$7E0E4D` holds the current song ID.
- Song ID 0 means "no music / stop". The routine returns immediately for it.
- `$8C8527` sends a command to the APU. The routine sends `$0E`, runs the upload
  (`JSR $835A`), then sends `$02`. The exact meaning of each command has not been
  traced.
- A second, hard-coded path at `$8C8320` plays song 0 or 1 directly
  (`LDA $819903`). The attract sequence uses it.

The game selects music by area: loading a map starts that area's song through its
normal flow.

## BRR samples (static extraction)

BRR is the S-DSP sample format: 9-byte blocks, one header byte
(`shift << 4 | filter << 2 | loop << 1 | end`) plus 8 data bytes holding 16 signed
4-bit samples. Filters 1 to 3 predict from the previous two output samples.
`Rom.decode_brr` in `soe/rom.py` implements the decoder with the canonical S-DSP
predictor formulas (as in BRRtools `brr.c`), including the 15-bit wrap.

The first approach decoded from every end flag in the sample banks. It produced
thousands of 3 ms fragments: an end flag tells where a sample stops, not where it
starts.

The current approach (`soe.audio.extract`) only decodes sample starts that the
music data actually references:

1. Scan the music data region for 3-byte values that, converted HiROM to file
   (`((snes >> 16) & 0x3F) << 16 | (snes & 0xFFFF)`), land inside a sample bank.
2. Keep a candidate only if its first block uses filter 0 (a fresh sample must not
   depend on previous output), it runs block by block to an end flag inside its
   bank, and it is at least 16 blocks long.
3. Sort by start and drop overlapping candidates. Real samples are disjoint; on
   overlap the candidate with more references wins.
4. Drop near-silent results (RMS below 20).

Output: `inst_XXXX.wav` (mono, 16-bit, 32 kHz) and `samples.json` with ROM offset,
block count, duration, RMS, an autocorrelation score (rough tonality), the loop
flag of the end block, and the reference count.

Limit: exact loop points are not stored next to the sample. They live in the S-DSP
sample directory (DIR) that the driver builds in audio RAM per song. `loop_point`
is therefore `null`. Reading the DIR from an SPC dump would give exact loop
offsets. The 32 kHz rate is the base rate at pitch `0x1000`; real pitch is per note.

## SPC ripping

A `.spc` file is a snapshot of the complete sound subsystem: 64 KiB audio RAM, 128
DSP registers, the 64-byte IPL ROM, and the SPC700 CPU registers. Any SPC player
resumes from that state and plays the song exactly as the console does, without
knowing the sequence format.

### Method

`tools/mesen/spc_rip.lua`, driven by `soe/soundcall.py`:

1. Reuse the map loader hijack (see
   [emulator-techniques.md](emulator-techniques.md)): an exec callback on
   `$908F68` writes the target map ID into `$0ADB`/`$0ADC` before the loader reads
   it. The game loads that area and starts its music through its own code.
2. Let the area run for `SOE_WAIT` frames (default 240).
3. Wait for a loud moment: sum the envelope registers (ENVX, DSP register
   `voice * 0x10 + 8`) of all 8 voices and dump only when the sum reaches
   `SOE_PEAK` (default 700), or after `SOE_PEAKMAX` extra frames.
4. Dump the APU via Mesen memory types `spcRam` (64 KiB), `spcDspRegisters` (128
   bytes), `spcRom` (64 bytes). Read SPC700 registers from `emu.getState()` (flat
   keys `spc.pc`, `spc.a`, `spc.x`, `spc.y`, `spc.ps`, `spc.sp`). Read the playing
   song ID from WRAM `$0E4D`.
5. `soundcall.assemble_spc` writes a v0.30 SPC file with an ID666 tag.

SPC file layout (`0x10200` bytes):

| Offset | Size | Content |
|---|---|---|
| `0x00000` | 33 | `SNES-SPC700 Sound File Data v0.30` |
| `0x00021` | 2 | `0x1A 0x1A` |
| `0x00023` | 1 | 26 (ID666 tag present) |
| `0x00024` | 1 | 30 (minor version) |
| `0x00025` | 2 | SPC700 PC |
| `0x00027` | 5 | A, X, Y, PSW, SP |
| `0x0002E` | | ID666 text tag (song title, game title, dumper) |
| `0x00100` | 65536 | audio RAM |
| `0x10100` | 128 | DSP registers |
| `0x10180` | 64 | unused |
| `0x101C0` | 64 | IPL ROM |

`python -m soe.soundcall all` rips every map (0..126), de-duplicates by song ID,
and writes one `song_XX.spc` per song plus a WAV preview and a README that maps
song IDs to maps. `python -m soe.soundcall selftest` rips map 16 and checks the
result.

### Verification

`soundcall.render_spc` plays the `.spc` through libgme (Blargg's `snes_spc` core)
and measures RMS per 0.5 s window. A rip counts as music only if it is clearly
non-silent and its loudness varies over time (a held tone or DC offset is flat).
The APU dump happens at a frame boundary, so occasionally the SPC700 sits in the
driver's idle loop and the `.spc` is valid but silent.
`rip_area_playing` re-runs the rip (up to 5 tries, usually 1 or 2) until the
rendered audio passes.

### Coverage

Area rips cover the field and town music. Battle, boss, event and menu cues that
no map plays as area music are not captured this way. The ripper reports the
song table IDs it did not see.

### Why not force a song ID

Forcing an arbitrary song was investigated in detail and does not produce a
playing song:

- Pinning `$0E4D` at the index computation (`$8C8595`) makes the routine upload
  the data of any song. This works deterministically for every ID, but uploaded
  data is not a playing song: the voices stay at envelope 0.
- Calling the routine through a trampoline (`JSL $8C8581 ; BRA self`, PC and A set
  via `emu.setState`) has two outcomes. With NMI enabled, the main loop re-asserts
  the area song. With NMI disabled, the per-frame NMI sound handler that actually
  starts the sequencer never runs, and the song stays silent.
- Several apparent successes were the title song still ringing. Comparing `$0E4D`
  with the requested ID at capture time exposed them.

Loading an area avoids all of this, because the game starts the song itself, and
`$0E4D` then reports the real playing ID.

## Sound driver in detail (Europe, traced and verified)

Everything in this section was traced on the Europe ROM with Mesen2 (no input from power-on) and verified with a
reference SPC700 + S-DSP that runs the real driver from Mesen2 APU dumps and stays identical to Mesen2 over 30 s
(ARAM including the echo buffer, DSP registers and internal DSP state, timers). re-evermore rebuilds the driver as
C++ (`engine/audio/driver*.cpp`) and reproduces the title song bit for bit (see "Rebuilding the driver" below).
Tools: `tools/mesen/apu_probe.lua` (port log, song changes, screenshots), `tools/mesen/apu_dump.lua` (full APU
dump on an SPC700 instruction boundary, including timer stages and DSP internals), `tools/mesen/apu_kon.lua`
(key-on log), `soe/spc_disasm.py` (SPC700 disassembler), `soe/spc_upload.py` (decode uploads from a port log).
Frame numbers are 50 Hz frames from power-on; they shift by one frame between runs because Mesen2 randomizes RAM
at power-on.

### What plays at power-on and on the title screen

| Frame | Event |
|---|---|
| 100 | Squaresoft logo, silent |
| 310-325 | IPL upload of the driver: 212-byte loader, then 6112 bytes from file `0x0180E0` to ARAM `$0700` |
| 349-379 | Upload script of song 0 (common data: sample table, samples, sound effect tables) |
| 388, 390 | KON `$FF` with all voice volumes 0 and envelopes 0: inaudible |
| 424 | `$7E0E4D` = 1 |
| 443-500 | Command `$0E` (driver hands over to the IPL loader), upload script of song 1, driver restarts at `$0700` |
| 501 | Command `$02` |
| 508 | Commands `$06` (parameter 0) and `$28` (parameter `$FF`) |
| 528 | First audible key-on: the title song is **song 1** |
| ~1900 | Song 1 has faded out (it runs about 28 s and does not loop) |
| 1638, 1699 | Commands `$30` (parameter 0) and `$04` (parameter `$0A`): sound effect `$0A` on the title screen |
| 2596-2662 | Command `$28` `$EF`, then fades and the next upload |
| 2663 | `$7E0E4D` = 37, the next song after the title screen times out |

Nothing is audible before song 1 (`apu_kon.lua`: the only key-ons before frame 509 are the two silent `$FF`).

### Command protocol

The CPU writes the parameter to `$2140`/`$2141`, a running counter to `$2142` and the command to `$2143`. The
driver polls port 2 at many points (routine `$0BF3`), reads it twice for stability, compares it with the last
counter (`$ED`), mirrors ports 0, 1 and 3 back and, for commands below `$4D`, calls the accept handler from the
table at ARAM `$0BA5` (indexed by the command byte). The usual accept handler (`$0C40`) clears the input ports
(`$F1` = `$B7`), acknowledges by writing the counter to output port 2 and appends the command to a 24-entry queue
(`$1087`/`$FD04`/`$FD1C`, indices `$EA`/`$EB`/`$EC`). The main loop executes queued commands through the table at
ARAM `$1DFC`. The game waits for the acknowledgement before it sends the next command.

| Command | Meaning (as far as traced) |
|---|---|
| `$02` | After an upload: clear the echo buffer, set the ramp targets of the main volume to `$7F`, enable the sequencer (accepted directly by `$0C79`, not queued) |
| `$04` | Start sound effect (parameter = effect number, table at `[$1EEE]`) |
| `$06` | Start song (parameter = song number - 1 in all 16 song changes of the slice run, 7.2 frames after `$02`) |
| `$0E` | Enter upload mode: the driver copies its loader (`$FE80`) to `$0000` and jumps there; the CPU then uses the IPL protocol |
| `$28` | Music volume (`$61`) |
| `$30` | Parameters for the next sound effect (`$0241`/`$0242`) |

### Upload scripts

The song pointer table at `0x19903` does not point to sequence data but to **upload scripts**: a 16-bit block count,
then per block a 16-bit length, a 24-bit SNES source address and a 16-bit ARAM destination. The source advances in
32 KiB windows (after `$xx:FFFF` comes `$xx+1:8000`). Song 0's script (407 blocks) is the common data loaded once at
boot; every other song's script is loaded on top of it (song 1: 34 blocks: sample table entries, samples,
instruments, track pointers, track data). The track data of a song is scattered over the sample banks (for song 1
at file `0x1E494`, `0x1E4A5`, `0x1F86A`, `0x1F8A8`, `0x1F8E7`, `0x2834A`, `0x29F75`, `0x2A857`, `0x2C079`).

ARAM of a song = driver image (file `0x0180E0`, 6112 bytes at `$0700`) + script of song 0 + script of the song. This
rebuild equals the Mesen2 dump after the song 1 upload in all 41662 uploaded bytes (`soe.audio.song_aram`,
`engine/audio/song_data.cpp`). The only differing bytes inside the driver image, `$1087-$108E`, are the command
queue.

The US release carries a different build of the driver at the same file offset (5908 of 6112 bytes differ, code
moved), with identical timer settings. The Europe tables above are not checked against the US ROM.

### ARAM layout (song 1 loaded)

| ARAM | Content |
|---|---|
| `$0000-$00EF` | driver variables (cleared at every driver entry) |
| `$0100-$06FF` | per-voice and per-track tables (cleared at entry); `$0200` is the DSP sample directory (DIR = 2): slot n for voice n, slot 9 is a temporary entry |
| `$0700-$1EDF` | driver code and tables (pitch table `$1510`/`$1600`, DSP register tables `$07DF-$0824`, GAIN rate table `$07B3`/`$07C9`, init table `$1151`, command tables `$0BA5`/`$1DFC`, sequence opcode table `$1C51`) |
| `$1EE0` | pointer table used by routine `$1063` (`$1EE1` also holds the echo buffer page `$D4`; offset `+2` instruments; `+4` software envelopes; `+$0C` echo settings; `+$0E` sound effects; `+$1A` song track lists) |
| `$1F00` | sample table: start and loop address per sample (4 bytes) |
| `$3AC0-$C3A9` | BRR samples and song data |
| `$D400-$FBFF` | echo buffer (ESA `$D4`, 10240 bytes) |
| `$FC00-$FFFF` | more per-voice and per-track tables |

Each BRR sample is preceded by a 3-byte header: a 16-bit pitch correction and a flag byte (bit 7: noise, bits 0-4
noise frequency; bits 5 and 6 control key-off and key-on handling in the DSP update).

### Timers, tempo and the 50/60 Hz question

The driver sets `$FA` = `$FB` = 160 and `$FC` = 32: timer 0 and 1 tick at 8 kHz / 160 = **50 Hz**, timer 2 at
64 kHz / 32 = **2 kHz**. The main loop (`$071E`) runs the 2 kHz volume ramp (`$074A`), the sequencer on timer 1
(`$16F0`, optionally gated by a tempo accumulator `$CE` += `$CD`, set by sequence opcode `$FA`; `$CD` = 0 means every
tick) and the DSP update on timer 0 (`$0830`). All three run on the APU's own oscillator (about 32040 samples/s,
24.6 MHz / 768), independent of the video timing. The music therefore plays at the same tempo on PAL and NTSC
consoles, and in an engine that runs its game logic at 60 Hz. The US driver uses the same timer values. Only
CPU-side events are frame-timed (when a song or sound effect starts, fades); they move with the game logic.

### Sequencer

Up to `$88` tracks per song (track list at `[$1EFA]`), each with a pointer (`$8F`/`$A3`+X), a wait counter
(`$B7`+X), a state (`$0366`+X: 0 off, 2 waiting, 4 reading events, 6 reading slide steps, 8 a slide step sounds) and a priority (`$02B2`+X). Tracks are processed in
priority order (list `$0107`); the 8 DSP voices are assigned dynamically by priority (`$0E92`), shared with sound
effects. Event bytes:

| Byte | Event |
|---|---|
| `$80-$BF` | note: pitch = byte - `$60`, next byte = duration in sequencer ticks |
| `$C0-$DF` | rest of (byte - `$BF`) ticks, releases the note |
| `$E0-$FF` | command via the table at `$1C51` (`$EF` note with explicit pitch byte, `$F0` track end, `$F2` track volume, `$F3` priority, `$F5` instrument, `$F6` loop start, `$F8`/`$FD`/`$FF` rests of 32/64/0 ticks without release, `$FA` tempo step, `$FB` panning offset, `$F4`/`$FC` next note without a new attack, `$EB`/`$EC` pitch slide, see below; the rest are not traced yet) |

A pitch slide (`$EC` releases the note first, `$EB` does not) replaces the events by packed steps (`$17E8`, wait at
`$173B`): the upper half of a byte is a pitch step (1 to 15 mean -7 to +7, in 1/20 semitone), the lower half its length
in ticks, 0 goes straight on to the next step. Upper half 0 makes it a command: 0 back to the events, 1 wait as long as
the next byte says, 2 release the note, 3 to 15 a wide step (next byte, signed). None of the songs and sound effects
plays one.

Pitch is computed in 1/20 semitone: note * 20 - 900 + fine tuning + loop transposition + per-voice offset +
sample pitch correction; routine `$14BC` turns it into the DSP pitch with a 240-step octave table (`$1510`/`$1600`)
shifted by octave.

### DSP update (50 Hz)

Per tick, four passes over the 8 voices: (1) read ENDX, switch samples (copy the sample table entry into the voice's
DIR slot; for the switch the voice plays slot 9, which holds the old loop address, so it does not click; read the
sample header: noise, pitch correction), decide key-ons; write KOFF; (2) target volumes left/right from volume and
panning (`$0228`/`$0230`+X), reached by the 2 kHz ramp; (3) pitch; (4) envelope: the driver keeps its own software
envelope (`$127C`, data from the instrument), multiplies it with track and music volume and steers the hardware
envelope towards it with GAIN (linear increase/decrease rates from `$07B3`/`$07C9`, compared with ENVX), then writes
pitch. Finally KON. The hardware ADSR is not used (ADSR1 = 0).

### Power-on garbage reaches the music

At song start the driver also sets up the silent voices with sample 0. No upload script writes the sample table
entry of sample 0 (`$1F00-$1F03`), so the driver reads whatever was in ARAM at power-on and the 3 header bytes in
front of that address. If that header has the noise flag, the driver writes the noise frequency into FLG, and every
later noise instrument sounds different. On real hardware the result depends on the power-on RAM contents; Mesen2
randomizes them per run. With zeroed ARAM the entry points to `$0000`, and the driver reads the header from `$FFFD-$FFFF`, where the IPL ROM is mapped (`$00 $C0 $FF`): the noise flag is set and the noise frequency becomes 31. re-evermore starts from zeros and behaves exactly like that (verified against Mesen2 with `--snes.ramPowerOnState=AllZeros`).

### Rebuilding the driver (re-evermore)

The driver code is not executed. Each routine that the title song and the title screen commands use is rebuilt as
C++ with the original control flow, the variables at their original ARAM addresses and the exact SPC700 cycle count
of every instruction, with DSP, timer and port accesses on the bus cycle of the original instruction (the S-DSP
reads its registers at fixed steps inside each sample, so a register write one cycle late can change a sample). Proof
in `tests/test_audio.cpp` against the real driver in the reference APU, both started from the dump at driver entry
after the song 1 upload with the CPU commands of the title screen replayed at their SPC cycle: 321805 control points
reached on the same cycle, 292342 DSP register writes identical (cycle, register, value), 961200 samples (30 s) of
32 kHz output identical. With ARAM rebuilt from the ROM instead of the dump (plus the 7 power-on bytes above copied
from the dump) the output is identical as well, and against a Mesen2 run with zeroed power-on RAM the ARAM rebuilt from the ROM needs no bytes from the dump at all. Paths that the title song does not use report the original
address instead of guessing.

### The slice in game order

`tools/mesen/apu_slice.lua` (driven by `soe/spc_slice.py`) runs the slice oracle (`tools/mesen/slice_oracle.lua`,
same inputs and Mesen2 switches as `soe.slice`) and adds a full APU dump at every driver entry (first instruction at
`$0700` after an upload) plus the log of all CPU writes to `$2140-$2143` while the driver runs. The ports are mirrored
in banks `$00-$3F` and `$80-$BF`, and the game writes them with whatever data bank is set (for example `$8C:2140`):
logging only banks `$00` and `$80` loses commands. Mesen2 2.1.1 exits after 6000 to 10000 frames of this script
(cause not found); `--from <checkpoint> --n0 <entries>` resumes from a slice checkpoint and continues the numbering.
`emu.getState()` reports the master clock with 32 bits only; the SPC cycle in the same line resolves the overflow.

Driver entries of the slice run (Europe, zeroed power-on RAM; frame = slice oracle frame):

| Entry | Frame | Song | Scene |
|---|---|---|---|
| 1 | 311 | - | the 212-byte loader runs at `$0700` before the driver is uploaded |
| 2 | 325 | - | driver only, no song data; ESA is still 0 and the DSP echo writes into page 0 |
| 3 | 377 | 0 | common data (samples, sound effects), silent key-ons |
| 4 | 497 | 1 | title, sound effect `$0A` |
| 5 | 2264 | 22 | name entry |
| 6 | 2724 | 29 | intro: Podunk 1965 |
| 7 | 7360 | 40 | explosion |
| 8 | 7863 | 38 | cinema |
| 9 | 12648 | 23 | laboratory |
| 10 | 15044 | 40 | teleport |
| 11 | 15301 | 29 | Omnitopia |
| 12 | 19031 | 23 | laboratory, first playable map |
| 13 | 19358 | 61 | bazooka |
| 14 | 19820 | 45 | first fight |
| 15 | 22353 | 26 | victory |
| 16 | 22684 | 46 | second robot wave |
| 17 | 24228 | 39 | flight |
| 18 | 24901 | 40 | crash |
| 19 | 25071 | 9 | jungle |

Without input the title runs out and song 37 follows (entry 5 at frame 2740 of a run without input,
`soe.spc_slice --attract 6000`).

Upload: command `$0E` (accepted directly through the table at `$0BA5`) keys off all voices (`$0D52` with Y = `$80`),
ramps all volumes to 0, sets FLG to `$3F`, copies the loader from `$FE80` (`$61` bytes) to `$0000` and jumps there.
The loader's last instructions are `MOV $F1,#$B0` (timers off, input ports cleared, IPL ROM on) and `JMP $0700`.
After every upload the CPU's command counter starts again at 2 (command `$02`). Only the new song's script is
uploaded; song 0's data stays. From command `$0E` to the driver entry the CPU needs about 1003 master cycles per
uploaded byte plus 8.53 million (20 frames), fitted to the 16 song changes of entries 4 to 19; the exact time varies
by up to 0.34 frames with NMI and frame position. Command `$02` follows 41616 to 41628 SPC half-cycles after the
entry, once (song 23, entry 9) 42127.

The song table has 71 entries (0 to 70); entry 71 points elsewhere. Song 58's script names sources behind the end of
the 3 MiB ROM (`$F4:0609`, `$FF:0100`); the slice never loads it.

More commands (execute table `$1DFC`, as far as traced):

| Command | Meaning |
|---|---|
| `$08` | sound effect A with priority Y & `$7F` (`$023E`) |
| `$10`, `$12`, `$24` | fade the echo volume `$023B` by Y every A ticks down (`$10`, `$24`) or up (`$12`); `$24` keys off all voices at the end (`$07.2`) |
| `$14` | stop fading |
| `$16` | fixed panning for all voices (`$03A2`, 0 = per instrument) |
| `$1A` | key off all voices (music and sound effects) |
| `$1C` | key off voices by Y: `$80`/`$FF` all, 0 only those playing sound effect A |
| `$26` | sound effect A with panning offset Y (`$0240`) |
| `$2A` | timer 1 target (`$FB`): sequencer tempo |
| `$2C` | no effect (`RET`) |
| `$2E`, `$34`, `$3C`, `$38` | store A in `$62`, `$023F`, `$0240`, YA in `$2E` |
| `$32` | sound effect priority A & `$7F` (`$023E`) |
| `$40` | fixed echo setting (`$0106`, `$FF` = per instrument, flag `$08.0`) |

Frame timing: frame F of the oracle starts at master cycle (F - 1) * 425568 + 225 * 1364 (start of vertical blank in
line 225); every logged write up to entry 8 lies in its frame. 181 of the 6004 checked writes, all in entries 9 to
19, lie up to 0.094 frames earlier (lines 196 to 224) and carry the next frame's label, while writes right after
vertical blank stay at line 225.0 to 225.5 up to frame 26072 (so the base does not drift). Probably main-loop writes
in lag frames; not verified.

re-evermore reproduces all of it: every driver entry from 2 on against the real driver (reference APU from the
entry dump, commands from the log, up to the next upload) with identical control points, DSP writes and output, and the
whole chain in the engine (`audio::Sound`: commands at their cycles, upload ends, song data from the extraction)
with bit-identical output in every section. At entry 2 the echo reads and writes `$0000-$0003`, so the driver's
table pointer at `$00/$01` changes under it and it reads I/O registers through `[$00]+Y`; the rebuild does these
reads on the original bus cycle. At each entry the engine's APU equals the Mesen2 dump in ARAM, DSP registers, timers
and echo state, except for the internal state of the voices (sample buffers, BRR position and latches) and ENDX: the
DSP keeps decoding the silent voices while the CPU overwrites ARAM byte by byte, the engine writes the song at once.
The bit-identical output of every section shows that this difference does not reach the sound. From power-on without
any dump (DSP reset state, the loader in page 0 before the first entry, data from the extraction) the engine's output
is bit-identical through the title and the first 60 s of song 37 of the run without input; the engine's command
script for this (`audio/title_sound.cpp`, 132 commands with frame and master-cycle offset, four upload ends) is the
only input, no port log. One register differs
there: after power-on Mesen2 reports FLG = 0, the engine holds `$E0` (reset value in ares); the output is identical
anyway.

## References

- Data Crystal ROM map (audio ranges): https://datacrystal.tcrf.net/wiki/Secret_of_Evermore/ROM_map
- Super Famicom Development Wiki, Seiken Densetsu 2 (Square SPC sequence format): https://wiki.superfamicom.org/seiken-densetsu-2
- SPC file format and players: libgme / Game_Music_Emu, https://github.com/libgme/game-music-emu
- BRRtools (BRR decoder reference): https://github.com/Optiroc/BRRtools
- Mesen2 Lua API (`spcRam`, `spcDspRegisters`, `spcRom`): https://www.mesen.ca/docs/apireference.html
