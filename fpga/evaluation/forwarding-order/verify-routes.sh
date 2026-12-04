#!/bin/sh
set -eu
this=$(cd "$(dirname "$0")" && pwd)
a="$this/adopted-224a6c5/fpga"
bin=$(cd "${OSS_CAD_BIN:?set OSS_CAD_BIN}" && pwd)
export ECP5_MODELS=$(cd "$bin/../share/yosys/ecp5" && pwd)
export HOME="$this/home" XDG_CONFIG_HOME="$this/home/.config" TMPDIR="$this/tmp"
cd "$this"
# Same independent decoded ordinary balances for both physical images.
python3 -B - <<'PY'
from pathlib import Path
Path('balances.hex').write_text(''.join(f'{15+3*k:016x}\n' for k in range(8192)))
PY
for arm in base-run adopted-run; do
  python3 -B "$a/test/check-image.py" "$arm/packed.json" balances.hex
  (cd "$arm";cp ../balances.hex balances.mem
   "$bin/iverilog" -g2012 -DCA_INIT_MEM -I"$ECP5_MODELS" -s tb_initial_image -o sim-image "$ECP5_MODELS/cells_sim.v" stripe.sv "$a/test/tb-initial-image.sv"
   "$bin/vvp" sim-image >test-image.log
   grep '^PASS' test-image.log)
done
mkdir -p routed-proof
cd routed-proof
for s in 281 293 307 311 331 337; do
  ref="$this/adopted-run/adopted-$s.routed.json"
  route="$this/base-run/row26-$s.routed.json"
  python3 -B "$this/check-io-boundary.py" "$ref" adopted
  python3 -B "$this/check-io-boundary.py" "$route" conventional
  python3 -B "$a/formal/check-routed.py" "$ref" reference.v
  "$bin/yosys" -Q -T -l "ref-$s.sat.log" -p 'read_verilog -sv formal_models.v reference.v; prep -top packed_miter -flatten; sat -seq 2 -prove-skip 1 -prove match 1 -verify' >/dev/null
  grep 'SAT proof finished - no model found: SUCCESS!' "ref-$s.sat.log"
  python3 -B "$this/check-control-routed.py" "$route" control.v "$ref"
  "$bin/yosys" -Q -T -l "ctrl-$s.sat.log" -p 'read_verilog -sv formal_models.v control.v; prep -top packed_miter -flatten; sat -seq 2 -prove-skip 1 -prove match 1 -verify' >/dev/null
  grep 'SAT proof finished - no model found: SUCCESS!' "ctrl-$s.sat.log"
done
for mod in sum accepted ce; do
 python3 -B "$this/check-control-routed.py" "$this/base-run/row26-281.routed.json" control-mutant.v "$this/adopted-run/adopted-281.routed.json" "$mod"
 "$bin/yosys" -Q -T -l "ctrl-mut-$mod.sat.log" -p 'read_verilog -sv formal_models.v control-mutant.v; prep -top packed_miter -flatten; sat -seq 2 -prove-skip 1 -prove match 1' >/dev/null
 grep 'SAT proof finished - model found: FAIL!' "ctrl-mut-$mod.sat.log"
done
