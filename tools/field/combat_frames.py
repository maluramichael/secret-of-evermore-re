"""Read frames.bin written by tools/mesen/combat_watch.lua and print values per frame.

    uv run python tools/field/combat_frames.py <frames.bin> <dump-ranges> <first> <last> <field> ... [--all]

<dump-ranges> is the CMB_DUMP string of the run. A field is "addr" (byte), "addr.w" (word) or "addr.l" (3 bytes),
addresses are hex WRAM offsets; "e<slot>+off" / "b+off" / "d+off" address monster slot, boy and dog entity blocks.
Only frames with a changed value are printed unless --all is given.
"""
import struct
import sys


def load(path: str, spec: str):
    ranges = [tuple(int(v, 16) for v in r.split("-")) for r in spec.split(",")]
    size = 4 + sum(hi - lo + 1 for lo, hi in ranges)
    data = open(path, "rb").read()
    frames = {}
    for o in range(0, len(data) - size + 1, size):
        frames[struct.unpack_from("<I", data, o)[0]] = data[o + 4:o + size]

    def offset(addr: int) -> int:
        pos = 0
        for lo, hi in ranges:
            if lo <= addr <= hi:
                return pos + addr - lo
            pos += hi - lo + 1
        raise KeyError(f"{addr:04X} not dumped")

    def read(frame: int, addr: int, n: int = 1) -> int:
        o = offset(addr)
        return int.from_bytes(frames[frame][o:o + n], "little")

    return frames, read


def address(name: str) -> int:
    if "+" in name:
        who, off = name.split("+")
        base = {"b": 0x4E89, "d": 0x4F37}.get(who)
        if base is None:
            base = 0x3DE5 + int(who[1:]) * 0x8E
        return base + int(off, 16)
    return int(name, 16)


def main(argv):
    show_all = "--all" in argv
    argv = [a for a in argv if a != "--all"]
    frames, read = load(argv[0], argv[1])
    fields = []
    for f in argv[4:]:
        name, _, kind = f.partition(".")
        fields.append((f, address(name), {"": 1, "w": 2, "l": 3}[kind]))
    print("frame " + " ".join(f[0] for f in fields))
    last = None
    for fr in range(int(argv[2]), int(argv[3]) + 1):
        if fr not in frames:
            continue
        vals = [f"{read(fr, a, n):0{2 * n}X}" for _, a, n in fields]
        if show_all or vals != last:
            print(fr, " ".join(v.rjust(len(f[0])) for v, f in zip(vals, fields)))
        last = vals


if __name__ == "__main__":
    main(sys.argv[1:])
