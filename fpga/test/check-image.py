"""Check the public initial image against all live bits of the generated ECP5 RAM."""

import json
import re
import sys
from pathlib import Path

WIDTH, KEYS = 64, 8192


def require(condition, message):
    if not condition:
        raise ValueError(message)


def main(packed_path, image_path):
    top = json.loads(Path(packed_path).read_text())["modules"]["ca_stripe_ingress"]
    rows = Path(image_path).read_text().splitlines()
    require(len(rows) == KEYS and all(re.fullmatch(r"[0-9a-fA-F]{16}", row) for row in rows),
            "expected 8,192 16-digit hexadecimal balances")
    expected = {f"ram_{plane}" for plane in range(WIDTH // 2)}
    cells = top["cells"]
    require({name for name, cell in cells.items() if cell["type"] == "DP16KD"} == expected,
            "expected precisely the 32 generated RAM planes")
    latest = top["netnames"]["latest"]["bits"]
    raw = top["netnames"]["raw"]["bits"]
    require(len(latest) == len(set(latest)) == len(raw) == len(set(raw)) == WIDTH,
            "each physical read and write lane must be distinct")
    clk = top["ports"]["clk"]["bits"]

    init = []
    modes = {"REGMODE_A": "NOREG", "REGMODE_B": "OUTREG",
             "WRITEMODE_A": "NORMAL", "WRITEMODE_B": "NORMAL", "GSR": "DISABLED"}
    for plane in range(WIDTH // 2):
        name = f"ram_{plane}"
        params, pins = (cells[name][field] for field in ("parameters", "connections"))
        require(all(params[key] == mode for key, mode in modes.items())
                and int(params["DATA_WIDTH_A"], 2) == int(params["DATA_WIDTH_B"], 2) == 2,
                f"{name}: expected width-2 NORMAL with B OUTREG")
        require(pins["CLKA"] == pins["CLKB"] == clk and pins["WEB"] == ["0"]
                and pins["OCEB"] == ["1"] and pins["RSTB"] == ["0"],
                f"{name}: unexpected read/write port configuration")
        for lane in (0, 1):
            bit = 2 * plane + lane
            require(pins[f"DOB{lane}"] == [raw[bit]]
                    and pins[f"DIA{lane}"] == [latest[bit]]
                    == cells[f"state_q_{bit}"]["connections"]["Q"],
                    f"{name}: incorrect logical bit at data lane {lane}")
        words = [params[f"INITVAL_{tag:02X}"] for tag in range(64)]
        require(all(re.fullmatch(r"[01]{320}", word) for word in words),
                f"{name}: malformed INITVAL")
        init.append([int(word, 2) for word in words])

    for key, row in enumerate(rows):
        # A physical row has eight x2 values, separated by parity at bit 8.
        # Each INITVAL holds 16 such 18-bit rows in 20-bit records.
        tag, offset = divmod(key, 128)
        word, lane = divmod(offset, 8)
        shift = 20 * word + 2 * lane + (lane >= 4)
        physical = sum(((plane[tag] >> shift) & 3) << (2 * i) for i, plane in enumerate(init))
        require(physical == ((1 << WIDTH) - 1) ^ int(row, 16),
                f"initial balance at key {key} differs: physical value {physical:016x}")

    print("PASS: all 524,288 live bits in 32 width-2 NORMAL/OUTREG EBRs match the complemented image.")


if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit(f"usage: {sys.argv[0]} PACKED_JSON INITIAL_BALANCES")
    main(*sys.argv[1:])
