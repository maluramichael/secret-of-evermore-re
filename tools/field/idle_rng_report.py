"""Evaluate the logs of tools/field/idle_rng.py (docs/rng.md).

    uv run python tools/field/idle_rng_report.py <run-dir> [<run-dir> ...]          table per run
    uv run python tools/field/idle_rng_report.py --model <run-dir> [<run-dir> ...]  cost model of the main pass
    uv run python tools/field/idle_rng_report.py --diff <base-dir> <other-dir>      first idle loops that differ
    uv run python tools/field/idle_rng_report.py --sweep <dir>                      all <checkpoint>-x<n> pairs

An "idle loop" is one E..X pair. "hungry" means a search block would still draw when the NMI ended the loop: the number
of draws of that frame is then cut by time. The cost model is a least-squares fit of the master cycles from the start of
the main-loop pass to the entry of the idle loop against counts of the work of the pass.
"""
import sys
from collections import Counter
from pathlib import Path

LINE = 1364  # master cycles per scanline


def parse(run):
    loops, cur, passes = [], None, None
    nmis = 0
    for raw in (Path(run) / "idle.txt").read_text().splitlines():
        f = raw.split()
        kind, frame, line, mc = f[0], int(f[1]), int(f[2]), int(f[3])
        if kind == "P":
            passes = {"mc": mc, "tick": int(f[4]), "nmis": 0, "rng": 0}
        elif kind == "N":
            nmis += 1
            if passes:
                passes["nmis"] += 1
            if cur and cur["nmi"] is None:
                cur["nmi"] = mc
        elif kind == "R":
            if f[6] == "1" and cur:
                cur["draws_mc"].append(mc)
            elif passes:
                passes["rng"] += 1
        elif kind == "E":
            cur = {"frame": frame, "line": line, "mc": mc, "caller": f[4], "actors": int(f[6]), "sprites": int(f[7]),
                   "ops": int(f[8]), "dma": int(f[9]), "blocks": f[10], "state": f[11] if len(f) > 11 else "",
                   "pass": passes, "lag": passes["nmis"] if passes else 0, "nmi": None, "draws_mc": [], "draws": None}
        elif kind == "X" and cur:
            cur.update(disp=int(f[5]), draws=int(f[6]), hungry=int(f[7]), exit=mc, blocks_out=f[8])
            loops.append(cur)
            cur, passes = None, None
    return loops, nmis


def searching(blocks):
    """Blocks the loop dispatches: held and not in straight mode."""
    n = 0
    for b in blocks.split(","):
        holder, flags = b.split(":")[:2]
        n += int(holder, 16) != 0 and not int(flags, 16) & 0x0200
    return n


def table(runs):
    print("run             loops frames  draws  draws/loop histogram          drawing  of those cut  margin min/median"
          "  lag passes")
    for run in runs:
        loops, nmis = parse(run)
        hist = Counter(x["draws"] for x in loops)
        drawing = [x for x in loops if x["draws"]]
        cut = sum(1 for x in drawing if x["hungry"])
        # margin: master cycles between the last draw before the NMI and that NMI. A frame whose main pass took that
        # much longer would have lost this draw.
        margins = sorted(x["nmi"] - max(d for d in x["draws_mc"] if d <= x["nmi"]) for x in drawing
                         if x["nmi"] and any(d <= x["nmi"] for d in x["draws_mc"]))
        lag = sum(1 for x in loops if x["lag"])
        m = f"{margins[0]}/{margins[len(margins) // 2]}" if margins else "-"
        print(f"{Path(run).name:15} {len(loops):5} {nmis:6} {sum(x['draws'] for x in loops):6}  "
              f"{str(dict(sorted(hist.items()))):36} {len(drawing):7} {cut:13}  {m:>17}  {lag:10}")


def solve(a, b):
    n = len(b)
    m = [row + [v] for row, v in zip(a, b)]
    for c in range(n):
        p = max(range(c, n), key=lambda r: abs(m[r][c]))
        m[c], m[p] = m[p], m[c]
        if abs(m[c][c]) < 1e-9:
            m[c][c] = 1e-9
        for r in range(n):
            if r != c:
                k = m[r][c] / m[c][c]
                m[r] = [x - k * y for x, y in zip(m[r], m[c])]
    return [m[i][n] / m[i][i] for i in range(n)]


def correlate(a, b):
    ma, mb = sum(a) / len(a), sum(b) / len(b)
    cov = sum((x - ma) * (y - mb) for x, y in zip(a, b))
    var = sum((x - ma) ** 2 for x in a) * sum((y - mb) ** 2 for y in b)
    return cov / var ** 0.5 if var else float("nan")


def work(runs):
    """Correlation of the draws of an idle loop with the time it had and with the work of the pass."""
    loops = [x for run in runs for x in parse(run)[0] if x["pass"] and x["nmi"]]
    columns = {"cycles from entry to NMI": lambda x: x["nmi"] - x["mc"], "actors": lambda x: x["actors"],
               "sprites": lambda x: x["sprites"], "script ops": lambda x: x["ops"], "DMA bytes": lambda x: x["dma"]}
    draws = [x["draws"] for x in loops]
    print("correlation of draws with:", ", ".join(f"{n} {correlate([f(x) for x in loops], draws):+.2f}"
                                                 for n, f in columns.items()))


def model(runs):
    work(runs)
    rows = []
    for run in runs:
        for x in parse(run)[0]:
            p = x["pass"]
            if p and not x["lag"]:  # passes without a frame change: the NMI handler is not part of the time
                rows.append(([1, x["actors"], x["sprites"], x["ops"], x["dma"], p["rng"], searching(x["blocks"])],
                             x["mc"] - p["mc"]))
    names = ["constant", "actors", "sprites", "script ops", "DMA bytes", "RNG calls", "search blocks"]
    k = len(names)
    coef = solve([[sum(r[0][i] * r[0][j] for r in rows) for j in range(k)] for i in range(k)],
                 [sum(r[0][i] * r[1] for r in rows) for i in range(k)])
    res = sorted(abs(y - sum(c * v for c, v in zip(coef, f))) for f, y in rows)
    print(f"passes {len(rows)}, main pass {min(r[1] for r in rows)}..{max(r[1] for r in rows)} master cycles")
    print("coefficients:", ", ".join(f"{n} {c:.1f}" for n, c in zip(names, coef)))
    print(f"absolute error in master cycles: median {res[len(res) // 2]:.0f}, 95 % {res[len(res) * 95 // 100]:.0f}, "
          f"max {res[-1]:.0f}  (one scanline = {LINE})")
    groups = {}
    for f, y in rows:
        groups.setdefault(tuple(f), []).append(y)
    multi = [v for v in groups.values() if len(v) > 1]
    spread = sorted(max(v) - min(v) for v in multi)
    # Upper bound for any rule over these counts plus the control blocks at the entry: take, for every combination,
    # the draw count seen most often (fitted and judged on the same data).
    loops = [x for run in runs for x in parse(run)[0] if x["pass"]]
    table_ = {}
    for x in loops:
        key = (x["actors"], x["sprites"], x["ops"], x["dma"], x["pass"]["rng"], x["lag"], x["blocks"])
        table_.setdefault(key, []).append(x["draws"])
    rep = [v for v in table_.values() if len(v) > 1]
    n = sum(map(len, rep))
    if n:
        hit = sum(Counter(v).most_common(1)[0][1] for v in rep)
        print(f"idle loops sharing counts and blocks with another one: {n} of {len(loops)}, best possible rule hits "
              f"{hit} ({100 * hit / n:.1f} %); {sum(len(set(v)) > 1 for v in rep)} of {len(rep)} groups have "
              f"different draw counts")
    gaps = sorted(b - a for x in loops for a, b in zip(x["draws_mc"], x["draws_mc"][1:]))
    if gaps:
        print(f"master cycles between two draws of one loop: min {gaps[0]}, median {gaps[len(gaps) // 2]}, "
              f"max {gaps[-1]}")
    if spread:
        print(f"passes with identical counts: {len(multi)} groups, spread of their time median "
              f"{spread[len(spread) // 2]}, max {spread[-1]} master cycles")


def pairs(base, other):
    """Idle loops of two runs from the same savestate that have the same pass number and the same state at entry."""
    a = {x["pass"]["tick"]: x for x in parse(base)[0] if x["pass"]}
    b = {x["pass"]["tick"]: x for x in parse(other)[0] if x["pass"]}
    return [(t, a[t], b[t]) for t in sorted(a.keys() & b.keys()) if a[t]["state"] and a[t]["state"] == b[t]["state"]]


def diff(base, other, limit=8):
    same = pairs(base, other)
    differ = [(t, x, y) for t, x, y in same if x["draws"] != y["draws"]]
    for tick, x, y in differ[:limit]:
        print(f"  pass {tick}: same state {x['state']} at entry, draws {x['draws']} (budget "
              f"{x['nmi'] - x['mc']}) vs {y['draws']} (budget {y['nmi'] - y['mc']})")
    print(f"{Path(base).name} vs {Path(other).name}: {len(same)} idle loops with identical state at entry, "
          f"{len(differ)} of them with a different number of draws")


def sweep(root):
    """<root>/<checkpoint>-x<extra scanlines>: compare every perturbed run with x0 of the same checkpoint."""
    totals = {}
    for base in sorted(Path(root).glob("*-x0")):
        cp = base.name.rsplit("-", 1)[0]
        for other in sorted(Path(root).glob(cp + "-x*")):
            extra = int(other.name.rsplit("x", 1)[1])
            if not extra or not (other / "idle.txt").exists():
                continue
            t = totals.setdefault(extra, [0, 0, 0, 0, set(), set()])
            same = pairs(base, other)
            for i, (_, x, y) in enumerate(same):
                t[0] += 1
                t[1] += x["draws"] != y["draws"]
                if i == 0:
                    t[2] += 1
                    t[3] += x["draws"] != y["draws"]
                t[4].add(cp)
                t[5].add(x["caller"])
    for extra, (n, d, first, first_d, cps, callers) in sorted(totals.items()):
        print(f"+{extra} scanlines: {len(cps)} checkpoints, {n} idle loops with identical state at entry, {d} with a "
              f"different number of draws; first loop per checkpoint: {first_d} of {first} differ; callers "
              f"{sorted(callers)}")


if __name__ == "__main__":
    if sys.argv[1] == "--model":
        model(sys.argv[2:])
    elif sys.argv[1] == "--sweep":
        sweep(sys.argv[2])
    elif sys.argv[1] == "--diff":
        diff(sys.argv[2], sys.argv[3])
    else:
        table(sys.argv[1:])
