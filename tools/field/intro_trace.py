"""Run tools/mesen/intro_trace.lua (slice oracle plus a per-pass script trace of the intro) through soe.mesen.run.

    uv run python tools/field/intro_trace.py <out-dir> <oracle-dir> [until-checkpoint] [from-checkpoint]

Resumes from the savestate of <from-checkpoint> (default 20-name-junge-eingegeben) in <oracle-dir> and runs to
<until-checkpoint> (default 72). The oracle part writes its checkpoint files into <out-dir>/oracle/ (flat files),
the trace writes <out-dir>/passes.txt, ops.txt and events.txt (format in intro_trace.lua).
"""
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT))
from soe.mesen import run  # noqa: E402
from soe.slice import MESEN_SWITCHES  # noqa: E402

out = Path(sys.argv[1])
oracle = Path(sys.argv[2])
until = sys.argv[3] if len(sys.argv) > 3 else "72"
start = sys.argv[4] if len(sys.argv) > 4 else "20-name-junge-eingegeben"
(out / "oracle").mkdir(parents=True, exist_ok=True)
env = {"INTRO_OUT": out.as_posix() + "/",
       "INTRO_ORACLE_LUA": (ROOT / "tools" / "mesen" / "slice_oracle.lua").as_posix(),
       "SOE_ORACLE_OUT": (out / "oracle").as_posix() + "/", "SOE_UNTIL": until,
       "SOE_RESUME_MSS": (oracle / start / "savestate.mss").as_posix(),
       "SOE_RESUME_TXT": (oracle / start / "resume.txt").as_posix()}
p = run(ROOT / "tools" / "mesen" / "intro_trace.lua", env=env, timeout=1500,
        args=MESEN_SWITCHES + ["--enableStdout", "--timeout=1400"])
(out / "mesen.log").write_bytes(p.stdout + p.stderr)
print("exit", p.returncode)
