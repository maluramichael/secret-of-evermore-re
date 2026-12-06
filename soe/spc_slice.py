"""APU capture along the slice run (tools/mesen/apu_slice.lua on top of tools/mesen/slice_oracle.lua).

Writes a full APU dump at every driver entry (after each upload) and the port log of the CPU commands
the slice sends while the driver runs, with the same inputs and Mesen switches as soe.slice.

    uv run python -m soe.spc_slice [until] [--frames 3000,8000]
    uv run python -m soe.spc_slice --from 33-vorspann-blitz-weiss --n0 7   # continue after entry 7
    uv run python -m soe.spc_slice --attract 6000 --out <dir>                # no input (song 37)

Output: --out, else ../re-evermore/.local/apu/slice/ next to this repository. The checkpoint files of
the slice oracle go to <out>/oracle/ (not needed afterwards).
"""
from __future__ import annotations

import argparse
import sys
from pathlib import Path

from soe.mesen import run as run_mesen
from soe.slice import LOG_SWITCHES, LUA as SLICE_LUA, MESEN_SWITCHES, ROOT

LUA = ROOT / "tools" / "mesen" / "apu_slice.lua"


def trim(out: Path, n0: int) -> None:
    """Before a resumed run: drop everything from driver entry n0 + 1 on (ports.txt lines and dumps)."""
    log = out / "ports.txt"
    text = log.read_text()
    cut = text.find(f"entry n={n0 + 1} ")
    if cut >= 0:
        log.write_text(text[:cut])
    for f in out.glob("e*_*"):
        num = f.name[1:].split("_", 1)[0]
        if num.isdigit() and int(num) > n0:
            f.unlink()


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("until", nargs="?", default="")
    ap.add_argument("--frames", default="", help="comma list of frames for main-loop dumps")
    ap.add_argument("--out", default=str(ROOT.parent / "re-evermore" / ".local" / "apu" / "slice"))
    ap.add_argument("--timeout", type=int, default=7200)
    ap.add_argument("--from", dest="resume", default="", help="resume from this slice checkpoint (folder name)")
    ap.add_argument("--n0", type=int, default=0, help="driver entries before the resumed run")
    ap.add_argument("--attract", type=int, default=0, help="no input, stop at this frame (no slice steps)")
    ap.add_argument("--oracle", default=str(ROOT.parent / "re-evermore" / ".local" / "oracle"),
                    help="slice oracle output with the checkpoint savestates")
    a = ap.parse_args()
    out = Path(a.out)
    (out / "oracle").mkdir(parents=True, exist_ok=True)
    env = {"SOE_APU_OUT": str(out) + "/", "SOE_SLICE_LUA": str(SLICE_LUA).replace("\\", "/"),
           "SOE_ORACLE_OUT": str(out / "oracle") + "/", "SOE_UNTIL": a.until, "SOE_APU_FRAMES": a.frames}
    env["SOE_APU_N0"] = str(a.n0)
    if a.n0:
        trim(out, a.n0)
    if a.attract:
        env["SOE_SLICE_LUA"] = ""
        env["SOE_APU_STOP"] = str(a.attract)
    if a.resume:
        cp = Path(a.oracle) / a.resume
        env["SOE_RESUME_MSS"] = (cp / "savestate.mss").as_posix()
        env["SOE_RESUME_TXT"] = (cp / "resume.txt").as_posix()
    p = run_mesen(LUA, env=env, timeout=a.timeout, args=MESEN_SWITCHES + LOG_SWITCHES)
    (out / "mesen.log").write_bytes(p.stdout + b"\n--- stderr ---\n" + p.stderr)
    print("mesen exit", p.returncode)
    sys.stdout.write((out / "oracle" / "run.txt").read_text() if (out / "oracle" / "run.txt").exists() else "no run.txt\n")
    return p.returncode


if __name__ == "__main__":
    sys.exit(main())
