"""Run tools/mesen/intro_bolt_rng.lua (slice oracle plus the random state of every bolt pass) through soe.mesen.run.

    uv run python tools/field/intro_bolt_rng.py <out-dir> <oracle-dir>

Resumes from the savestate of checkpoint 54 in <oracle-dir> and runs past the last bolt of the intro (frame 15760,
checkpoint 59). The oracle part writes its checkpoint files into <out-dir>/oracle/, the log is <out-dir>/rng.txt.
"""
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT))
from soe.mesen import run  # noqa: E402
from soe.slice import MESEN_SWITCHES  # noqa: E402

out = Path(sys.argv[1]).resolve()
oracle = Path(sys.argv[2]).resolve()
start = oracle / "54-vorspann-ob-er-geht"
(out / "oracle").mkdir(parents=True, exist_ok=True)
env = {"INTRO_OUT": out.as_posix() + "/", "INTRO_TO": "15760",
       "INTRO_ORACLE_LUA": (ROOT / "tools" / "mesen" / "slice_oracle.lua").as_posix(),
       "SOE_ORACLE_OUT": (out / "oracle").as_posix() + "/", "SOE_UNTIL": "59",
       "SOE_RESUME_MSS": (start / "savestate.mss").as_posix(),
       "SOE_RESUME_TXT": (start / "resume.txt").as_posix()}
p = run(ROOT / "tools" / "mesen" / "intro_bolt_rng.lua", env=env, timeout=900,
        args=MESEN_SWITCHES + ["--enableStdout", "--timeout=850"])
(out / "mesen.log").write_bytes(p.stdout + p.stderr)
print("exit", p.returncode)
