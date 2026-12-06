"""Reference model of the hit roll and damage formula (docs/combat.md), checked against a combat probe run.

    uv run python tools/field/combat_model.py <rom.sfc> <run-dir> [<run-dir> ...]

Reads events.txt, rng.txt and frames.bin of tools/mesen/combat_watch.lua (the run needs CMB_EXEC with at least
8FB99B,8FBA2C,8FBA37,8FBA39,8FC021,8FC02E and CMB_DUMP set to DUMP below) and predicts from the RNG state before each call: the hit threshold
($8FB99B), hit or miss, and the damage ($8FC002). Exit code 1 when a prediction differs.
"""
from __future__ import annotations

import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from combat_frames import load  # noqa: E402

DUMP = "0000-01FF,0A00-0BFF,0E00-0FFF,2200-29FF,3364-3DE4,3DE5-4E88,4E89-50A6,6387-66FF"


def rng_step(s: list[int], carry: int) -> tuple[list[int], int]:
    """$80859B: four 16-bit words $0133/$0135/$0137/$0139, ROL/ADC chain with the caller's carry.

    Returns the new words and the value left in A (the new $0133)."""
    w = list(s)
    c = carry

    def part(src: int, add: int, bump: int) -> None:
        nonlocal c
        a = (w[src] << 1) | c
        c = a >> 16
        a &= 0xFFFF
        if c:
            w[bump] = (w[bump] + 1) & 0xFFFF
        t = a + w[add] + c
        c = t >> 16
        w[src] = t & 0xFFFF

    part(3, 1, 2)   # $0139 = rol($0139) + $0135, carry bumps $0137
    part(2, 0, 1)   # $0137 = rol($0137) + $0133, carry bumps $0135
    part(1, 2, 0)   # $0135 = rol($0135) + $0137, carry bumps $0133
    part(0, 3, 3)   # $0133 = rol($0133) + $0139, carry bumps $0139
    return w, w[0]


def below(n: int, value: int) -> int:
    """$80AD61: high word of the 16 x 16 bit product, i.e. a number in 0..n-1."""
    return (n * value) >> 16


def hit_threshold(rom: bytes, evade: int, hit: int) -> int:
    """$8FB9B9-$8FBA24: row from the target's evade, column from the attacker's hit chance (already adjusted)."""
    def word(o: int) -> int:
        return rom[o] | rom[o + 1] << 8

    row = word(0x0FBA44 + (((evade + 1) >> 1) & 0xFFFE))
    col = max(0, min(hit, 100)) & 0xFFFC
    return word(0x0F0000 + row + (col >> 1))


def scale_by_charge(power: int, charge: int) -> int:
    """$8FBFC0: charge +$2E of the attacker."""
    if charge < 0x200:
        return power >> 2
    if charge < 0x400:
        return power >> 1
    if charge < 0x800:
        return power
    if charge < 0xC00:
        return power << 1
    return power << 2


def damage(power: int, defense: int, value: int) -> int:
    """$8FC002: base = max(1, power - defense/4); (3 * base + 2 * rnd(base + 1)) / 4, then capped at 999."""
    base = max(1, power - (defense >> 2))
    return min(999, (3 * base + 2 * below(base + 1, value)) >> 2)


BOY, ROBOT_RECORD = 0x4E89, 0x0ECA20     # file offset of the Guardbot record $8ECA20


def stats(rom: bytes, run: Path):
    """(evade, hit) of an entity in a frame: the boy from the dumped WRAM, the robots from their ROM record."""
    frames, read = load(str(run / "frames.bin"), DUMP)

    def get(frame: int, entity: int) -> tuple[int, int]:
        if entity == BOY:
            return read(frame - 1, 0x0A45, 2), read(frame - 1, 0x0A47, 2)
        return rom[ROBOT_RECORD + 0x1F], rom[ROBOT_RECORD + 0x21]

    return get


def check(rom: bytes, run: Path) -> int:
    get = stats(rom, run)
    rng = {}
    for line in (run / "rng.txt").read_text().split("\n"):
        f = line.split()
        if len(f) < 7:
            continue
        rng.setdefault((int(f[0]), f[1]), []).append((int(f[2][2:]), [int(v, 16) for v in f[3:7]]))
    events = []
    for line in (run / "events.txt").read_text().split("\n"):
        f = line.split()
        if len(f) < 17:
            continue
        events.append({"frame": int(f[0]), "pc": f[1], "a": int(f[2][2:], 16), "y": int(f[4][2:], 16),
                       "attacker": int(f[6], 16), "dp02": int(f[7], 16), "dp12": int(f[8], 16)})

    used: dict[tuple, int] = {}

    def draw(frame: int, caller: str) -> int:
        key = (frame, caller)
        i = used.get(key, 0)
        used[key] = i + 1
        carry, state = rng[key][i]
        return rng_step(state, carry)[1]

    bad = hits = damages = 0
    value = threshold = base = 0
    for e in events:
        if e["pc"] == "8FB99B":             # $8FB9B9-$8FBA24: the table threshold from both records
            threshold = hit_threshold(rom, get(e["frame"], e["y"])[0], get(e["frame"], e["attacker"])[1] + 1)
            value = None
        elif e["pc"] == "8FBA2C":
            if e["a"] != threshold:
                bad += 1
                print(f"{run.name} frame {e['frame']}: threshold {e['a']:04X} model {threshold:04X}")
            value = draw(e["frame"], "8FBA2C") & 0x7FFF
        elif e["pc"] in ("8FBA37", "8FBA39"):
            hits += 1
            if value is None:               # threshold 0: miss without a random number ($8FBA28)
                ok = threshold == 0 and e["pc"] == "8FBA39"
            else:
                ok = value == e["a"] and (value < threshold) == (e["pc"] == "8FBA37")
            if not ok:
                bad += 1
                print(f"{run.name} frame {e['frame']}: roll {value} / {e['a']:04X} threshold {threshold:04X}")
        elif e["pc"] == "8FC021":           # about to call the RNG: $12 = base, $02 = base + 1
            base = e["dp12"]
        elif e["pc"] == "8FC02E":
            damages += 1
            r = draw(e["frame"], "80AD67")
            want = (3 * base + 2 * below(base + 1, r)) >> 2
            ok = want == e["a"]
            bad += not ok
            print(f"{run.name} frame {e['frame']}: attacker {e['attacker']:04X} target {e['y']:04X} "
                  f"base {base} damage {e['a']} model {want}{'' if ok else '  MISMATCH'}")
    print(f"{run.name}: {hits} hit rolls, {damages} damage rolls, {bad} mismatches")
    # The threshold must come from the table: list the distinct ones seen.
    print(f"{run.name}: thresholds seen " + ", ".join(sorted({f'{e['a']:04X}' for e in events if e['pc'] == '8FBA2C'})))
    return bad


def main(argv: list[str]) -> int:
    rom = Path(argv[0]).read_bytes()
    print("table check: robot->boy", f"{hit_threshold(rom, 34, 21):04X}", "boy->robot", f"{hit_threshold(rom, 0, 31):04X}")
    bad = sum(check(rom, Path(d)) for d in argv[1:])
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
