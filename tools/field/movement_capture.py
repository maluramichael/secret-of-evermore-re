"""Movement captures for re-evermore S6 (docs/movement.md): runs tools/mesen/movement_capture.lua from a slice
checkpoint savestate with scripted inputs, one output folder per run.

    uv run python tools/field/movement_capture.py <oracle-dir> [run ...]          # all runs or the named ones
    uv run python tools/field/movement_capture.py <oracle-dir> --trace <run> a-b   # plus an instruction trace

Output: <oracle-dir>/movement/<run>/{frames.bin, init_wram.bin, inputs.txt, checkpoint.txt, poke.txt[, exec.txt]}.
Every run starts at checkpoint 72-erste-spielbare-karte (frame 19182); frame 1 of a run is oracle frame 19183.
"""
from __future__ import annotations

import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT))
from soe.mesen import run  # noqa: E402
from soe.slice import MESEN_SWITCHES  # noqa: E402

CHECKPOINT = "72-erste-spielbare-karte"

# Inputs in frames. The first 52 frames without input match the oracle (the text box closes by itself).
RUNS = {
    # the oracle's own inputs 19183-19296 (trace.csv "held"): up to the container, B
    "oracle": "none:52,up:26,right:13,none:1,b:2,none:20",
    # straight lines with stops (the stop script) and a turn while walking
    "straight": "none:20,up:30,none:10,right:40,none:10,down:30,left:40,none:10,left:6,right:6,none:20",
    # the four diagonals
    "diagonal": "none:20,up+left:40,none:8,up+right:40,none:8,down+right:40,none:8,down+left:40,none:20",
    # head-on into walls: up against the back wall, left and right into the side walls, down into the edge
    "walls": "none:20,up:120,left:150,right:240,down:110,none:20",
    # diagonal along walls (sliding) and into inner corners
    "slide": "none:20,up+left:160,down+right:60,up+right:160,down+left:200,none:20",
    # down the corridor below the pad (the camera follows towards the bottom edge of the map), then left and right
    # along the bottom
    "corridor": "none:20,down:420,left:120,right:200,up:40,none:20",
    # into the corridor slightly off centre: blocked by the partial wall cells (nibbles 7 and 8)
    "corridor-edge": "none:20,left:10,down:120,right:30,down:60,none:20",
    # A (the run button $0B23) with the d-pad: running needs $2262 bit 1, which is clear here, so the boy walks
    "run": "none:20,a+right:40,a+up:30,a+left:40,none:20",
    # boy put elsewhere on the map (MOVE_POKE, see POKES): the camera pans at its speed limit and stops at the map
    # edge; walking into the bounds and to the screen edge
    "poke-topleft": "none:60,left:40,up:40,right:20,down:20,none:10",
    "poke-bottomright": "none:60,right:50,down:40,left:30,none:10",
    # below the two NPCs of the lower hall (radius 8 each): walking into them, then along them
    "poke-npc": "none:40,up:50,right:30,up:20,left:60,down:10,none:10",
}

# Start position of the boy for the poke runs (map pixels).
POKES = {"poke-topleft": "40,40", "poke-bottomright": "720,790", "poke-npc": "416,750"}


def main(argv):
    oracle = Path(argv[1])
    trace_run, trace = None, ""
    names = []
    i = 2
    while i < len(argv):
        if argv[i] == "--trace":
            trace_run, trace = argv[i + 1], argv[i + 2]
            names.append(trace_run)
            i += 3
        else:
            names.append(argv[i])
            i += 1
    names = names or list(RUNS)
    cp = oracle / CHECKPOINT
    for name in names:
        out = oracle / "movement" / name
        out.mkdir(parents=True, exist_ok=True)
        env = {"MOVE_MSS": (cp / "savestate.mss").as_posix(), "MOVE_OUT": out.as_posix() + "/",
               "MOVE_INPUTS": RUNS[name], "MOVE_TRACE": trace if name == trace_run else "",
               "MOVE_POKE": POKES.get(name, "")}
        (out / "inputs.txt").write_text(RUNS[name] + "\n")
        (out / "checkpoint.txt").write_text(CHECKPOINT + "\n")
        p = run(ROOT / "tools" / "mesen" / "movement_capture.lua", env=env, timeout=900,
                args=MESEN_SWITCHES + ["--enableStdout", "--timeout=800"])
        (out / "mesen.log").write_bytes(p.stdout + p.stderr)
        size = (out / "frames.bin").stat().st_size if (out / "frames.bin").exists() else 0
        print(f"{name}: exit {p.returncode}, frames.bin {size} bytes")


if __name__ == "__main__":
    main(sys.argv)
