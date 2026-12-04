#!/bin/sh
set -eu
case $# in 2|3);;*) echo "usage: $0 OSS_CAD_BIN NEW_WORK_DIRECTORY [INITIAL_BALANCES]" >&2; exit 2;; esac
bin=$(cd "$1" && pwd); src=$(cd "$(dirname "$0")" && pwd)
lib=$(cd "$bin/../share/yosys/ecp5" && pwd)
image=; if [ "$#" -eq 3 ]; then image=$(realpath "$3");fi
hardcaml=; if [ -n "${CA_HARDCAML_REF:-}" ]; then hardcaml=$(realpath "$CA_HARDCAML_REF");fi
mkdir "$2"; cd "$2"
python3 -B - "$image" <<'PY'
from pathlib import Path
import re,sys
if sys.argv[1]:
 rows=Path(sys.argv[1]).read_text().splitlines()
 if len(rows)!=8192 or any(not re.fullmatch(r'[0-9a-fA-F]{16}',r) for r in rows): raise ValueError('initial balances: expected 8192 16-digit hex lines')
 balances=[int(x,16) for x in rows]
else: balances=[15+3*k for k in range(8192)]
# Physical H is W-bit complement. The caller's image is the ordinary balance.
Path('init.mem').write_text(''.join(f'{(2**64-1)^b:016x}\n' for b in balances))
PY
cp "$src/rtl/conditional-update.sv" stripe.sv; cp "$src/test/registered-ingress.sv" ingress.sv
for w in 64 9;do a=13; [ "$w" -eq 64 ] || a=4
 set --
 if [ "$w" -eq 64 ] && [ -n "$hardcaml" ]; then set -- -DCA_HARDCAML_TRACE "$hardcaml"; fi
 "$bin/iverilog" -g2012 -DCA_POISON_ORACLE -I"$lib" -s tb_conditional_update_l2 -Ptb_conditional_update_l2.W="$w" -Ptb_conditional_update_l2.A="$a" -o "sim$w" "$@" "$lib/cells_sim.v" stripe.sv "$src/test/tb-conditional-update.sv"
 "$bin/vvp" "sim$w" >"test$w.log"; grep -E '^PASS |^Independent' "test$w.log"
done
"$bin/yosys" -Q -T -l synth.log -p 'read_verilog -DCA_INIT_MEM -sv stripe.sv ingress.sv; synth_ecp5 -top ca_stripe_ingress -json mapped.json' >/dev/null
python3 -B "$src/ecp5/pack-oreg.py"
"$bin/nextpnr-ecp5" --25k --package CABGA381 --speed 6 --freq 250 --out-of-context --json packed.json --pack-only --write unplaced.json >unplaced.log 2>&1
python3 -B "$src/ecp5/make-placement.py" unplaced.json placement.json
cp "$src/ecp5/floorplan.json" map.json
for n in ${SEEDS:-1 2 3 4 5 6 7 8 9 10 11 12};do
 "$bin/nextpnr-ecp5" --25k --package CABGA381 --speed 6 --freq 250 --out-of-context --timing-allow-fail --seed "$n" --json packed.json --pre-place "$src/ecp5/place.py" --report "seed$n.report.json" --write "seed$n.routed.json" >"seed$n.log" 2>&1
 grep 'Max frequency' "seed$n.log"|tail -1
done
