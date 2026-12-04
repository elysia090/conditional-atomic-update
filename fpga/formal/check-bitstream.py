"""Check the generated native ECP5 roles in an offline pack/unpack round trip."""

import hashlib
import json
import os
import re
import subprocess
import tempfile
from pathlib import Path


def require(condition, message):
    if not condition:
        raise ValueError(message)


def read_config(path):
    tiles, groups, banks = {}, [], {}
    section = bank = None
    for line in path.read_text().splitlines():
        if line.startswith("."):
            directive, *fields = line.split()
            section = bank = None
            if directive == ".tile":
                section = tiles.setdefault(fields[0], {})
            elif directive == ".tile_group":
                section = {}
                groups.append((fields, section))
            elif directive == ".bram_init":
                wid = int(fields[0])
                require(wid not in banks, f"{path}: duplicate BRAM WID {wid}")
                bank = banks[wid] = []
        elif section is not None and line.startswith(("enum: ", "word: ")):
            _, key, value = line.split()
            require(key not in section or section[key] == value, f"{path}: conflicting {key}")
            section[key] = value
        elif bank is not None and line.strip():
            bank.extend(int(word, 16) for word in line.split())
    return tiles, groups, banks


def main():
    config = Path("functional.config")
    decoded = Path("decoded.config")
    bitstream = Path("functional.bit")
    top = json.loads(Path("functional.routed.json").read_text())["modules"]["top"]
    cells = top["cells"]
    defaults = dict(re.findall(r"^\.config_enum (\S+) (\S+)\s*$",
                               Path(os.environ["ECP5_BITS_DB"]).read_text(), re.M))
    placed, ebr_groups, packed_init = read_config(config)
    unpacked, _, decoded_init = read_config(decoded)
    roles = [f"state_q_{bit}" for bit in range(64)] + ["answer_q"]
    require({name for name, cell in cells.items()
             if cell["parameters"].get("LSRMODE") == "PRLD"} == set(roles),
            "expected exactly the 65 generated preload roles")
    # This is an ordinary bitstream, not an OOC netlist: verify the actual
    # IO cells and global clock stage rather than equating pad and core nets.
    def pad(port, direction):
        return [cell["connections"] for cell in cells.values()
                if cell["type"] == "TRELLIS_IO" and cell["parameters"]["DIR"] == direction
                and cell["connections"]["B"] == top["ports"][port]["bits"]]

    [clock_pad] = pad("clk", "INPUT")
    [result_pad] = pad("result", "OUTPUT")
    [clk] = [cell["connections"]["CLKO"] for cell in cells.values()
             if cell["type"] == "DCCA" and cell["connections"]["CLKI"] == clock_pad["O"]
             and not cell["connections"]["CE"]]
    require(cells["answer_q"]["connections"]["Q"] == result_pad["I"],
            "answer preload must drive the top-level result")
    drivers = {bits[0]: (cell, pin) for cell in cells.values()
               for pin, bits in cell["connections"].items()
               if cell["port_directions"][pin] == "output" and len(bits) == 1}

    encoded_roles = set()
    for role in roles:
        cell = cells[role]
        bel = cell["attributes"]["NEXTPNR_BEL"]
        loc = re.fullmatch(r"X(\d+)/Y(\d+)/(SLICE[A-D])\.FF([01])", bel)
        require(cell["type"] == "TRELLIS_FF" and loc is not None, f"{role}: not a placed ECP5 FF")
        x, y, sl, half = loc.groups()
        tile, reg = f"R{y}C{x}:PLC2", f"{sl}.REG{half}"
        require(cell["connections"]["CLK"] == clk, f"{role}: wrong clock")
        driver, pin = drivers[cell["connections"]["DI"][0]]
        require(driver["type"] == "TRELLIS_COMB" and driver["parameters"]["MODE"] == "CCU2"
                and pin == "F" and driver["attributes"]["NEXTPNR_BEL"] == f"X{x}/Y{y}/{sl}.K{half}",
                f"{role}: cold DI must be the local carry output")
        params = {"LSRMODE": "PRLD", "SD": "1", "REGSET": "RESET", "CEMUX": "1",
                  "GSR": "DISABLED", "SRMODE": "LSR_OVER_CE"}
        require(all(cell["parameters"][key].strip() == value for key, value in params.items()),
                f"{role}: wrong routed preload settings")
        mode = {f"{reg}.LSRMODE": "PRLD", f"{reg}.SD": "1", f"{reg}.REGSET": "RESET",
                f"{sl}.CEMUX": "1", f"{sl}.GSR": "DISABLED", f"{sl}.MODE": "CCU2"}
        for table in (placed, unpacked):
            for key, value in mode.items():
                require(table[tile].get(key, defaults.get(key)) == value,
                        f"{role}: wrong serialized {tile}.{key}")
        encoded_roles.add((tile, f"{reg}.LSRMODE"))
    require(len(encoded_roles) == 65, "preload BELs must be distinct")
    for table in (placed, unpacked):
        require({(tile, key) for tile, enums in table.items()
                 for key, value in enums.items() if key.endswith(".LSRMODE") and value == "PRLD"}
                == encoded_roles, "serialized preload roles differ")

    planes = {f"ram_{plane}" for plane in range(32)}
    require({name for name, cell in cells.items() if cell["type"] == "DP16KD"} == planes,
            "expected exactly 32 generated DP16KD planes")
    groups_by_wid = {}
    for tile_names, options in ebr_groups:
        for key, value in options.items():
            if match := re.fullmatch(r"(EBR[0-3])\.WID", key):
                wid = int(value[::-1], 2)  # Config words are written least-significant bit first.
                require(wid not in groups_by_wid, f"duplicate EBR group WID {wid}")
                groups_by_wid[wid] = (match.group(1), tile_names, options)

    seen = set()
    for role in sorted(planes):
        cell = cells[role]
        attrs, params = cell["attributes"], cell["parameters"]
        wid = int(attrs["WID"], 2)
        require(wid not in seen, f"{role}: duplicate WID")
        seen.add(wid)
        bel = attrs["NEXTPNR_BEL"]
        x, y, ebr = re.fullmatch(r"X(\d+)/Y(\d+)/(EBR[0-3])", bel).groups()
        block, tile_names, options = groups_by_wid[wid]
        require(block == ebr and re.search(rf"_R{y}C{x}:", tile_names[0]),
                f"{role}: configuration WID {wid} is not attached to {bel}")
        pins = cell["connections"]
        require(pins["CLKA"] == pins["CLKB"] == clk, f"{role}: wrong clock")
        plane = int(role.removeprefix("ram_"))
        require(all(pins[f"DIA{lane}"] == cells[f"state_q_{2 * plane + lane}"]["connections"]["Q"]
                    for lane in (0, 1)),
                f"{role}: wrong serialized write lane")
        modes = {"REGMODE_A": "NOREG", "REGMODE_B": "OUTREG", "GSR": "DISABLED"}
        require(all(params[key] == value for key, value in modes.items())
                and int(params["DATA_WIDTH_A"], 2) == int(params["DATA_WIDTH_B"], 2) == 2
                and params["WRITEMODE_A"] == params["WRITEMODE_B"] == "NORMAL",
                f"{role}: wrong routed EBR modes")
        modes.update({"MODE": "DP16KD", "DP16KD.DATA_WIDTH_A": "2", "DP16KD.DATA_WIDTH_B": "2",
                      "DP16KD.WRITEMODE_A": "NORMAL", "DP16KD.WRITEMODE_B": "NORMAL"})
        require(all(options[f"{ebr}.{key}"] == value for key, value in modes.items()),
                f"{role}: wrong serialized EBR modes")

        # nextpnr 2b232794 writes 16 physical 18-bit rows per INITVAL, with
        # two pad bits per row; the config serializes each row as two 9-bit words.
        predicted = []
        for i in range(64):
            word = int(params[f"INITVAL_{i:02X}"], 2)
            predicted.extend((word >> (20 * row + half)) & 0x1FF
                             for row in range(16) for half in (0, 9))
        require(packed_init[wid] == decoded_init[wid] == predicted,
                f"{role}: packed/unpacked INIT words do not match the routed EBR")
    require(seen == set(groups_by_wid) == set(packed_init) == set(decoded_init),
            "unexpected EBR groups or initialization payloads")

    # Trellis can print overlapping EBR enum aliases on decode. Test exact
    # equality of their encoding, not textual equality of those aliases.
    data = bitstream.read_bytes()
    with tempfile.TemporaryDirectory(prefix="ecp5-bitstream-check-") as temp:
        roundtrip = Path(temp) / "roundtrip.bit"
        for source in (config, decoded):
            subprocess.run(["ecppack", str(source), str(roundtrip)], check=True)
            require(roundtrip.read_bytes() == data, f"{source}: changed the bitstream on packing")

    print("65/65 state + answer BELs: PRLD, SD1, REGSET RESET, CEMUX=1, GSR=DISABLED, CCU2.")
    print("32/32 EBRs: width-2 NORMAL/NOREG-OUTREG and matching packed/unpacked INIT; both configs repack byte-exact.")
    for path in (config, bitstream, decoded):
        print(path, hashlib.sha256(path.read_bytes()).hexdigest())


if __name__ == "__main__":
    main()
