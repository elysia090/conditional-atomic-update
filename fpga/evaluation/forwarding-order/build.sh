#!/bin/sh
set -eu
[ "$#" -eq 2 ]
this=$(cd "$(dirname "$0")" && pwd)
a="$this/adopted-224a6c5/fpga"
bin=$(cd "${OSS_CAD_BIN:?set OSS_CAD_BIN}" && pwd)
lib=$(cd "$bin/../share/yosys/ecp5" && pwd)
export HOME="$this/home" XDG_CONFIG_HOME="$this/home/.config" TMPDIR="$this/tmp"
export PATH="$bin:$PATH"
in=$(realpath "$1")
cd "$2"
cp "$in" stripe.sv; cp "$a/test/registered-ingress.sv" ingress.sv
python3 -B - <<'PY'
from pathlib import Path
Path('init.mem').write_text(''.join(f'{((1<<64)-1)^(15+3*k):016x}\n' for k in range(8192)))
PY
for w in 64 9; do
 a_bits=13; [ "$w" -eq 64 ] || a_bits=4
 iverilog -g2012 -DCA_POISON_ORACLE -I"$lib" -s tb_conditional_update_l2 \
   -Ptb_conditional_update_l2.W="$w" -Ptb_conditional_update_l2.A="$a_bits" -o "sim$w" \
   "$lib/cells_sim.v" stripe.sv "$a/test/tb-conditional-update.sv"
 vvp "sim$w" >"test$w.log"
 grep '^PASS ' "test$w.log"
done
yosys -Q -T -l synth.log -p 'read_verilog -DCA_INIT_MEM -sv stripe.sv ingress.sv; synth_ecp5 -top ca_stripe_ingress -json mapped.json' >/dev/null
python3 -B "$a/ecp5/pack-oreg.py"
nextpnr-ecp5 --25k --package CABGA381 --speed 6 --freq 250 --out-of-context --json packed.json --pack-only --write unplaced.json >unplaced.log 2>&1
python3 -B "$a/ecp5/make-placement.py" unplaced.json placement.json
