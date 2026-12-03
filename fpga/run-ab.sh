#!/usr/bin/env bash
set -euo pipefail

if [ "$#" -lt 2 ]; then
  printf 'usage: %s CAD_BIN NEW_WORK_DIRECTORY [KEYS_LIST] [SEED_LIST]\n' "$0" >&2
  exit 2
fi
cad=$(realpath "$1")
work=$(realpath -m "$2")
root=$(cd "$(dirname "$0")" && pwd)
read -r -a keys_list <<< "${3:-1024 8192}"
read -r -a seeds <<< "${4:-1 2 3}"
mkdir -- "$work"
cd "$work"
cp -- "$root"/rtl/*.sv "$root"/test/*.sv .
"$cad/yosys" -V
"$cad/nextpnr-ecp5" --version

for keys in "${keys_list[@]}"; do
  case "$keys" in
    256) a=8 ;;
    1024) a=10 ;;
    8192) a=13 ;;
    *) echo "unsupported key count: $keys" >&2; exit 2 ;;
  esac
  "$cad/iverilog" -g2012 -s tb_pair_ab -Ptb_pair_ab.A="$a" -o "sim-K$keys" \
    pair-ab-arithmetic.sv pair-ab-shell.sv tb-pair-ab.sv
  "$cad/vvp" "sim-K$keys"

  shell=pair-ab-shell.sv
  if [ "$keys" -eq 8192 ]; then
    # Same initial values, but avoid expanding the initialization loop in Yosys.
    python3 - <<'PY'
from pathlib import Path

source = Path("pair-ab-shell.sv").read_text()
init_loop = "initial for (integer i=0; i<(1<<A); i=i+1) bank[i]=W'(INIT_BASE+3*i);"
assert source.count(init_loop) == 1
Path("init8192.mem").write_text("".join(f"{15 + 3*i:016x}\n" for i in range(8192)))
Path("shell-readmem.sv").write_text(
    source.replace(init_loop, 'initial $readmemh("init8192.mem", bank, 0, (1<<A)-1);')
)
PY
    shell=shell-readmem.sv
  fi

  for group in 1 0; do
    name="K$keys-G$group"
    "$cad/yosys" -Q -p "read_verilog -sv pair-ab-arithmetic.sv $shell; \
      chparam -set W 64 -set A $a -set CHUNK 64 -set CHUNKS 1 -set PREP 4 \
      -set GROUP4 $group -set XCOLL 0 ca_pair_ab; \
      synth_ecp5 -noiopad -top ca_pair_ab -json $name.json" > "$name.synth.log"
    for seed in "${seeds[@]}"; do
      [[ "$seed" =~ ^[0-9]+$ ]] || { echo "invalid seed: $seed" >&2; exit 2; }
      "$cad/nextpnr-ecp5" --25k --package CABGA381 --speed 6 --out-of-context \
        --threads 1 --freq 250 --timing-allow-fail --seed "$seed" --json "$name.json" \
        --write "$name.s$seed.pnr.json" --report "$name.s$seed.report.json" \
        > "$name.s$seed.route.log" 2>&1
    done
  done
done

python3 - <<'PY'
from collections import Counter
import csv
import json
from pathlib import Path

writer = csv.writer(open("results.csv", "w", newline=""))
writer.writerow(["keys", "group4", "seed", "fmax_mhz", "lut4", "ff", "bram", "dsp"])
for p in sorted(Path(".").glob("K*-G*.report.json")):
    name, seed, _, _ = p.name.split(".")
    keys, group = name.split("-")
    netlist = json.loads(Path(name + ".json").read_text())
    types = Counter(c["type"] for c in netlist["modules"]["ca_pair_ab"]["cells"].values())
    route = json.loads(p.read_text())
    use = route["utilization"]
    writer.writerow([int(keys[1:]), int(group[1:]), int(seed[1:]),
                     f'{route["fmax"]["clk"]["achieved"]:.6f}',
                     types["LUT4"], use["TRELLIS_FF"]["used"],
                     use["DP16KD"]["used"], use["MULT18X18D"]["used"]])
PY
cat results.csv
