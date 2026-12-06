"""Run tools/mesen/text_probe.lua with a deterministic power-on and a connected controller.

    uv run python tools/text_probe.py <out_dir> [KEY=VALUE ...] [--timeout S]

KEY=VALUE pairs become the TP_* environment of the probe (N, PRESS, AUTO, DUMPAT, SHOT, MAXDUMPS, DELAY),
e.g. N=6000 PRESS=2200:start:4 AUTO=1. Mesen runs through soe.mesen.run (one instance per machine) with
--snes.ramPowerOnState=AllZeros (Mesen fills WRAM with random values otherwise) and
--snes.port1.type=SnesController (the portable settings.json has no controller, so emu.setInput does nothing).
"""
from __future__ import annotations

import os
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT))

from soe.mesen import run  # noqa: E402

ARGS = ["--snes.ramPowerOnState=AllZeros", "--snes.port1.type=SnesController"]


def main(argv: list[str]) -> int:
    if len(argv) < 2:
        print(__doc__)
        return 2
    out = Path(argv[1])
    (out / "shots").mkdir(parents=True, exist_ok=True)
    env = {"TP_OUT": str(out) + os.sep}
    timeout = 900
    rest = argv[2:]
    i = 0
    while i < len(rest):
        if rest[i] == "--timeout":
            timeout = int(rest[i + 1])
            i += 2
            continue
        k, _, v = rest[i].partition("=")
        env["TP_" + k.upper()] = v
        i += 1
    p = run(ROOT / "tools" / "mesen" / "text_probe.lua", env=env, timeout=timeout, args=ARGS)
    sys.stdout.write(p.stdout.decode("utf-8", "replace"))
    sys.stderr.write(p.stderr.decode("utf-8", "replace"))
    return p.returncode


if __name__ == "__main__":
    sys.exit(main(sys.argv))
