"""nmi.txt and passes.txt for a title dump folder, from a log of tools/mesen/title_sprite_probe.lua.

    uv run python tools/title_passes.py <probe.txt> <dump_dir>

nmi.txt, one line per frame F: the NMI that ran before frame F started.
    F done tick cgram_pending bg_pending f3c
  done          1 if the sprite upload ran (finalize done, $D9 != 0 and $0F3C == 0): the pass was complete
  tick          $0B19 at the NMI (the pass that ran or was running)
  cgram_pending CGRAM queue entries the NMI sent ($1290/$1292, 7 bytes each)
  bg_pending    1 if the BG VRAM queue ($013B/$013D) had entries
  f3c           $0F3C at the NMI (object stamping in progress: the NMI skips the VRAM queues)

passes.txt, one line per main-loop pass:
    tick frames carry
  frames        NMIs between the RNG draw $8FDCCF of the previous pass and this one: the frames $8FDBFD sees between
                two reads of the frame counter $0100 (1 = no lag)
  carry         the carry the original had at that draw (0/1, -1 if the log cannot tell), for checking the lag model
                (re-evermore engine/scene/title_script_actors.cpp, TitleActors::tick)
"""
import re
import sys
from pathlib import Path


def rng_step(s, carry):
    """$80859B on the words $0133, $0135, $0137, $0139."""
    w = list(s)

    def one(src, inc, add, c):
        a = w[src]
        out = a & 0x8000
        a = ((a << 1) | c) & 0xFFFF
        if out:
            w[inc] = (w[inc] + 1) & 0xFFFF
        a += w[add] + (1 if out else 0)
        c = 1 if a > 0xFFFF else 0
        w[src] = a & 0xFFFF
        return c

    c = one(3, 2, 1, carry)
    c = one(2, 1, 0, c)
    c = one(1, 0, 2, c)
    one(0, 3, 3, c)
    return tuple(w)


def main(log, dump):
    nmi_out = open(Path(dump) / 'nmi.txt', 'w')
    pass_out = open(Path(dump) / 'passes.txt', 'w')
    last_nmi = None
    last_t = None
    tick = None
    nmis = 0
    pending = None
    for line in open(log):
        m = re.match(r'N (\d+) (\d+) (\d+) t=(\w+) b=\w+ q=\w+/\w+ bg=(\w+)/(\w+) cq=(\w+)/(\w+)', line)
        if m:
            f3c, d9 = int(m.group(1)), int(m.group(2))
            last_t = int(m.group(4), 16)
            bgw, bgr = int(m.group(5), 16), int(m.group(6), 16)
            cqw, cqr = int(m.group(7), 16), int(m.group(8), 16)
            last_nmi = (1 if d9 and not f3c else 0, last_t, ((cqw - cqr) % 0xE0) // 7, int(bgw != bgr), f3c)
            nmis += 1
        elif line.startswith('X loop'):
            tick = last_t + 1 if last_t is not None else None
        elif line.startswith('f ') and last_nmi:
            nmi_out.write(f'{int(line.split()[1])} {" ".join(map(str, last_nmi))}\n')
        elif line.startswith('r '):
            stack, st = line.split()[1:3]
            state = tuple(int(st[i:i + 4], 16) for i in range(0, 16, 4))
            if pending:
                t, frames, before = pending
                carry = 0 if rng_step(before, 0) == state else 1 if rng_step(before, 1) == state else -1
                if t is not None:
                    pass_out.write(f'{t} {frames} {carry}\n')
                pending = None
            if stack.startswith('D2DC8F'):
                pending = (tick, nmis, state)
                nmis = 0


if __name__ == '__main__':
    main(sys.argv[1], sys.argv[2])
