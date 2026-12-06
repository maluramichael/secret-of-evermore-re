"""Run tools/mesen/combat_watch.lua (slice oracle plus combat probes) once, via soe.mesen.run.

    uv run python tools/field/combat_probe.py <out-dir> <oracle-dir> <from-checkpoint> <until> [KEY=VALUE ...]

The oracle directory is only read (savestate and resume file of <from-checkpoint>); everything is written to
<out-dir> (oracle files into <out-dir>/oracle/). KEY=VALUE pairs are the CMB_* settings of combat_watch.lua.
"""
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT))
from soe.mesen import run  # noqa: E402
from soe.slice import MESEN_SWITCHES  # noqa: E402

out, oracle, start, until = Path(sys.argv[1]).resolve(), Path(sys.argv[2]).resolve(), sys.argv[3], sys.argv[4]
(out / "oracle").mkdir(parents=True, exist_ok=True)
env = {"CMB_OUT": out.as_posix() + "/", "CMB_ORACLE_LUA": (ROOT / "tools" / "mesen" / "slice_oracle.lua").as_posix(),
       "SOE_ORACLE_OUT": (out / "oracle").as_posix() + "/", "SOE_UNTIL": until,
       "SOE_RESUME_MSS": (oracle / start / "savestate.mss").as_posix(),
       "SOE_RESUME_TXT": (oracle / start / "resume.txt").as_posix()}
env |= dict(e.split("=", 1) for e in sys.argv[5:])
check = out / "lua_check.txt"
run(ROOT / "tools" / "mesen" / "lua_check.lua", timeout=60,
    env={"CHK_FILE": (ROOT / "tools" / "mesen" / "combat_watch.lua").as_posix(), "CHK_OUT": check.as_posix()})
if check.read_text().strip() != "ok":
    raise SystemExit(check.read_text())
p = run(ROOT / "tools" / "mesen" / "combat_watch.lua", env=env, timeout=1500,
        args=MESEN_SWITCHES + ["--enableStdout", "--timeout=1400"])
(out / "mesen.log").write_bytes(p.stdout + p.stderr)
err = out / "oracle" / "error.txt"
print("exit", p.returncode, (out / "oracle" / "run.txt").read_text().split() if (out / "oracle" / "run.txt").exists() else "no run.txt")
if err.exists():
    print(err.read_text())
