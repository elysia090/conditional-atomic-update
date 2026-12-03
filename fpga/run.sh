#!/bin/sh
set -eu
if [ "$#" -ne 2 ]; then
  printf '%s\n' "usage: $0 OSS_CAD_BIN NEW_WORK_DIRECTORY" >&2
  exit 2
fi
bin=$(cd "$1" && pwd)
src=$(cd "$(dirname "$0")" && pwd)
mkdir "$2"
cd "$2"
for config in '8 6 0' '8 6 1' '13 11 0' '13 11 1'; do
  set -- $config
  "$bin/iverilog" -g2012 -s tb_pair_residue8 \
    -Ptb_pair_residue8.A="$1" -Ptb_pair_residue8.BANK_A="$2" \
    -Ptb_pair_residue8.SUPPRESS="$3" -o sim \
    "$src/rtl/pair-residue8.sv" "$src/test/tb-pair-residue8.sv"
  "$bin/vvp" sim
done
"$bin/yosys" -Q -T -l synth.log -p \
  "read_verilog -sv \"$src/rtl/pair-residue8.sv\"; synth_ecp5 -top ca_pair_residue8 -json mapped.json" >/dev/null
python3 -B "$src/pack-oreg.py" mapped.json packed.json
for seed in 1 2 3; do
  "$bin/nextpnr-ecp5" --25k --package CABGA381 --speed 6 --freq 250 \
    --out-of-context --timing-allow-fail --seed "$seed" --json packed.json \
    --report "seed$seed.report.json" --write "seed$seed.routed.json" \
    >"seed$seed.log" 2>&1
done
