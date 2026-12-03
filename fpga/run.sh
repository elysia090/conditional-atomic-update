#!/bin/sh
set -eu
case "$#" in
  2|3) ;;
  *) printf '%s\n' "usage: $0 OSS_CAD_BIN NEW_WORK_DIRECTORY [INITIAL_IMAGE]" >&2; exit 2 ;;
esac
bin=$(cd "$1" && pwd)
src=$(cd "$(dirname "$0")" && pwd)
lib=$(cd "$bin/../share/yosys/lattice" && pwd)
image=
if [ "$#" -eq 3 ]; then image=$(realpath "$3"); fi
mkdir "$2"
cd "$2"
python3 -B - "$image" <<'PY'
from pathlib import Path
import re
import sys

if sys.argv[1]:
    rows = Path(sys.argv[1]).read_text().splitlines()
    if len(rows) != 8192 or any(not re.fullmatch(r'[0-9a-fA-F]{16}', x) for x in rows):
        raise ValueError("initial image must have 8192 rows of 16 hex digits")
else:
    rows = [f'{15 + 3 * key:016x}' for key in range(8192)]
Path('init.mem').write_text('\n'.join(rows) + '\n')
PY
for a in 8 13; do
  for suppress in 0 1; do
    "$bin/iverilog" -g2012 -I "$lib" -s tb_optional_debit_ccu \
      -Ptb_optional_debit_ccu.A="$a" -Ptb_optional_debit_ccu.SUPPRESS="$suppress" \
      -o sim "$lib/cells_sim_ecp5.v" "$src/rtl/conditional-update.sv" \
      "$src/test/tb-conditional-update.sv"
    "$bin/vvp" sim >"sim.$a.$suppress.log"
    grep '^PASS ' "sim.$a.$suppress.log"
  done
done
"$bin/yosys" -Q -T -l synth.log -p \
  "read_verilog -DCA_INIT_MEM -sv \"$src/rtl/conditional-update.sv\"; synth_ecp5 -top ca_optional_debit_ccu -json mapped.json" >/dev/null
python3 -B "$src/pack-oreg.py" mapped.json packed.json 32
for seed in 1 2 3; do
  "$bin/nextpnr-ecp5" --25k --package CABGA381 --speed 6 --freq 250 \
    --out-of-context --timing-allow-fail --seed "$seed" --json packed.json \
    --report "seed$seed.report.json" --write "seed$seed.routed.json" \
    >"seed$seed.log" 2>&1
done
