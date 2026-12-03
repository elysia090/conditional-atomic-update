"""Move only checked external read-register FFs into ECP5 DP16KD."""
from collections import Counter, defaultdict
import json
import sys


def check(ok, why):
    if not ok:
        raise ValueError(why)


def pack(source):
    [top] = [m for m in source["modules"].values()
             if int(m.get("attributes", {}).get("top", "0"), 2)]
    cells, nets = top["cells"], top["netnames"]
    sinks = defaultdict(list)
    for name, cell in cells.items():
        for port, direction in cell["port_directions"].items():
            if direction == "input":
                for bit in cell["connections"][port]:
                    if isinstance(bit, int):
                        sinks[bit].append((name, port))
    want = {}
    for b in range(4):
        stem = f"state_bank.depth[{b}].part."
        src, dst = (nets[stem + key] for key in ("sampled", "rd_data"))
        check(not any("init" in n.get("attributes", {}) for n in (src, dst)),
              "a read flop has a defined initial state")
        check(len(src["bits"]) == len(dst["bits"]) == 72, "unexpected bank shape")
        want.update(zip(src["bits"], dst["bits"]))
    check(len(want) == len(set(want.values())) == 288, "non-unique read bits")
    migrated, blocks = {}, 0
    for cell in cells.values():
        if cell["type"] != "DP16KD":
            continue
        p, a = cell["connections"], cell["parameters"]
        check(a["REGMODE_B"] == "NOREG" and a["GSR"] == "DISABLED"
              and int(a["DATA_WIDTH_B"], 2) == int(a["DATA_WIDTH_A"], 2) == 9
              and all(p[k] == ["0"] for k in ("RSTB", "WEB"))
              and p["OCEB"] == ["1"], "unexpected DP16KD read port")
        hits = 0
        for port, bits in p.items():
            if not port.startswith("DOB") or len(bits) != 1 or bits[0] not in want:
                continue
            [bit] = bits
            [(name, pin)] = sinks[bit]
            c = cells[name]
            q, f = c["connections"], c["parameters"]
            check(name not in migrated and pin == "DI" and c["type"] == "TRELLIS_FF"
                  and q["CLK"] == p["CLKB"] and q["LSR"] == ["0"]
                  and q["DI"] == [bit] and q["Q"] == [want[bit]]
                  and f["CEMUX"].strip() == "1" and f["CLKMUX"] == "CLK"
                  and f["GSR"] == "DISABLED", "read flop is not equivalent to OREG")
            p[port] = q["Q"]
            migrated[name] = bit
            hits += 1
        check(hits == 9, "DP16KD did not contribute exactly one full stripe")
        a["REGMODE_B"] = "OUTREG"
        blocks += 1
    check(blocks == 32 and set(migrated.values()) == set(want),
          "read bits not completely covered")
    for name in migrated:
        del cells[name]
    return Counter(c["type"] for c in cells.values())


if __name__ == "__main__":
    with open(sys.argv[1]) as f:
        source = json.load(f)
    counts = pack(source)
    with open(sys.argv[2], "w") as f:
        json.dump(source, f)
    print("32 DP16KD OUTREG, 288 vetted FFs migrated:", dict(counts))
