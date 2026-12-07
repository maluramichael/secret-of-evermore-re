"""Run tools/mesen/idle_rng_watch.lua (slice oracle plus the idle loop $8F97C8) via soe.mesen.run, one run.

    uv run python tools/field/idle_rng.py <out-dir> <oracle-dir> <from-checkpoint> <until> <frames> [mesen switch ...]

<from-checkpoint> is a checkpoint folder of the slice oracle (its savestate and tracker file are read, nothing is
written there). <frames> counts from the checkpoint's frame. Extra switches go to Mesen, e.g.
--snes.ppuExtraScanlinesBeforeNmi=20 (more CPU time per frame). Writes <out-dir>/idle.txt and two screenshots.
"""
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT))
from soe.mesen import run  # noqa: E402
from soe.slice import MESEN_SWITCHES  # noqa: E402

out, oracle = Path(sys.argv[1]).resolve(), Path(sys.argv[2]).resolve()
start, until, frames, extra = sys.argv[3], sys.argv[4], int(sys.argv[5]), sys.argv[6:]
(out / "oracle").mkdir(parents=True, exist_ok=True)
first = int((oracle / start / "resume.txt").read_text().split()[0]) + 2
env = {"INTRO_OUT": out.as_posix() + "/", "INTRO_FROM": str(first), "INTRO_TO": str(first + frames),
       "INTRO_ORACLE_LUA": (ROOT / "tools" / "mesen" / "slice_oracle.lua").as_posix(),
       "SOE_ORACLE_OUT": (out / "oracle").as_posix() + "/", "SOE_UNTIL": until,
       "SOE_RESUME_MSS": (oracle / start / "savestate.mss").as_posix(),
       "SOE_RESUME_TXT": (oracle / start / "resume.txt").as_posix()}
p = run(ROOT / "tools" / "mesen" / "idle_rng_watch.lua", env=env, timeout=900,
        args=MESEN_SWITCHES + extra + ["--enableStdout", "--timeout=800"])
(out / "mesen.log").write_bytes(p.stdout + p.stderr)
print("exit", p.returncode, "frames", first, first + frames)
