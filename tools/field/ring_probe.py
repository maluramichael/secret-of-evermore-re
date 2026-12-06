"""The Mesen runs behind docs/ring-menu.md, one at a time (tools/field/combat_probe.py, soe.mesen.run).

    uv run python tools/field/ring_probe.py <scenario> <oracle-dir> [out-dir]

oracle   slice oracle inputs from checkpoint 78 (the ring tour, frames 20157-21238)
close    slice oracle inputs from checkpoint 85, pictures around the end of a closing ring
run2     own inputs, inventory set by poke: alchemy ring, weapon ring, two-step equip, ammo ring
run3     own inputs, inventory set by poke, robots held: item ring, ring up/down, equipment rings, dog ring
run4     own inputs, robots held: Action page, status pages of boy and dog, Window Prefs, Control Prefs

The default out-dir is assets/dumps/ring/<scenario>. The oracle directory is only read.
"""
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
DUMP = ("0000-00FF,0100-01FF,0340-04FF,05A0-063F,06A3-07A2,07A4-085F,0A00-0AFF,0B00-0B9F,0BF0-0CBF,0DD0-0DFF,"
        "0F40-0FAF,127A-128F,1430-143F,22D0-2370,3DD0-4020,4E89-5030,6187-6388,AC42-AE61")


def frames(*spans):
    return ",".join(str(f) for span in spans for f in range(span[0], span[1] + 1, span[2] if len(span) > 2 else 1))


def free(keys, poke, end, states):
    return {"driver": "ring_keys.lua", "from": "78-kampf-beginn", "until": "x",
            "env": {"CMB_FROM": "20155", "CMB_TO": str(end), "RING_END": str(end), "RING_KEYS": keys, "CMB_POKE": poke,
                    "CMB_SHOTS": frames((20180, end, 5)), "CMB_STATE": states}}


HOLD_ROBOTS = "20156:3F11:0120,20156:3F9F:0120"
SCENARIOS = {
    "oracle": {"driver": "slice_oracle.lua", "from": "78-kampf-beginn", "until": "kampf-roboter-1-besiegt", "env": {
        "CMB_FROM": "20150", "CMB_TO": "21240",
        "CMB_SHOTS": frames((20156, 20200), (20204, 20320), (20329, 20380), (20660, 20700), (20808, 20840),
                            (21104, 21200), (21209, 21232)),
        "CMB_STATE": "20156,20159,20160,20170,20182,20206,20222,20226,20233,20286,20290,20302,20318,20346,20422,"
                     "20476,20517,20690,20730,20829,21019,21140,21165,21196,21222",
        "CMB_WATCH": "0009-000A,05A7-05AC,0615-061E,0BFB-0BFC"}},
    "close": {"driver": "slice_oracle.lua", "from": "85-ring-targeting", "until": "ring-window-edit", "env": {
        "CMB_FROM": "20665", "CMB_TO": "20740", "CMB_SHOTS": frames((20709, 20720)), "CMB_STATE": "20712,20713,20714"}},
    "run2": free(
        "20158:y:2,20200:down:2,20240:left:2,20270:down:2,20310:left:2,20340:b:2,20380:y:2,20400:b:2,20440:b:2,"
        "20500:y:2,20540:down:2,20580:left:40,20660:down:2,20700:up:2,20750:up:2,20800:down:2,20840:down:2,"
        "20880:right:2,20900:right:2,20930:b:2,20970:down:2,21010:up:2,21050:y:2,21090:y:2,21130:y:2,21170:right:2,"
        "21200:b:2,21300:y:2,21400:y:2,21440:right:2,21465:right:2,21490:right:2,21515:right:2,21545:b:2,21660:y:2,"
        "21760:y:2,21800:x:2,21840:a:2,21880:y:2",
        "20156:2315:0302,20156:2317:0001,20156:22DA:2042,20156:231D:0001,20156:2329:0001,20156:0AD2:0200,"
        "20156:0AD4:FF04,20156:2258:0007",
        21940, "20195,20232,20262,20302,20335,20365,20444,20535,20575,20655,20695,20745,20835,20965,21005,21045"),
    "run3": free(
        "20158:y:2,20200:up:2,20240:left:40,20320:down:2,20360:right:2,20390:right:2,20420:b:2,20460:down:2,"
        "20500:down:2,20540:up:2,20580:b:2,20620:y:2,20660:right:2,20690:b:2,20790:down:2,20830:r:2,20880:y:2,"
        "20970:y:2,21000:right:2,21025:right:2,21050:right:2,21075:right:2,21100:b:2,21180:down:2,21210:right:2,"
        "21240:left:2,21270:y:2,21360:y:2,21390:right:2,21420:b:2,21500:r:2,21580:y:2,21660:y:2,21700:x:2,"
        "21750:y:2,21800:a:2,21820:x:2,21870:y:2",
        "20156:2315:0302,20156:2317:0001,20156:22DA:2042,20156:231D:0101,20156:2329:0101,20156:2335:0001,"
        "20156:2341:0001,20156:0AD2:0200,20156:0AD4:FF04,20156:2258:0007," + HOLD_ROBOTS + ",21640:4F47:0104",
        21900, "20215,20360,20445,20485,20525,20765,21165,21480,21545,21720"),
    "run4": free(
        "20158:y:2,20200:left:2,20230:b:2,20330:down:2,20355:right:2,20380:left:2,20405:up:2,20440:y:2,20540:y:2,"
        "20575:right:2,20600:b:2,20690:r:2,20790:r:2,20890:y:2,20990:y:2,21025:left:2,21050:left:2,21075:left:2,"
        "21105:b:2,21200:right:2,21230:down:2,21260:left:2,21290:up:2,21320:y:2,21420:y:2,21455:right:2,21485:b:2,"
        "21570:up:2,21600:select:2,21640:y:2",
        HOLD_ROBOTS, 21720, "20320,20400,20680,20770,21190,21310,21560,21630"),
}

if __name__ == "__main__":
    name, oracle = sys.argv[1], sys.argv[2]
    scenario = SCENARIOS[name]
    out = sys.argv[3] if len(sys.argv) > 3 else f"assets/dumps/ring/{name}"
    mesen = ROOT / "tools" / "mesen"
    env = {"CMB_ORACLE_LUA": (mesen / "ring_watch.lua").as_posix(),
           "RING_DRIVER": (mesen / scenario["driver"]).as_posix(), "CMB_DUMP": DUMP} | scenario["env"]
    sys.exit(subprocess.call([sys.executable, str(ROOT / "tools" / "field" / "combat_probe.py"), out, oracle,
                              scenario["from"], scenario["until"], *(f"{k}={v}" for k, v in env.items())], cwd=ROOT))
