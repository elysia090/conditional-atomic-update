#!/bin/sh
# The single production/review entry. All generated HDL stays in the run directory.
set -eu
case $# in 2|3);;*) echo "usage: $0 OSS_CAD_BIN ABSENT_RUN_DIRECTORY [BALANCES]" >&2; exit 2;; esac
bin=$(cd "$1" && pwd)
root=$(cd "$(dirname "$0")" && pwd)
run=$(realpath "$2")
image=
if [ "$#" = 3 ]; then image=$(realpath "$3"); fi
models="$bin/../share/yosys/lattice"
export PATH="$bin:$PATH"
export TMPDIR="$run/tmp" PYTHONDONTWRITEBYTECODE=1
export ECP5_BITS_DB="$bin/../share/trellis/database/ECP5/tiledata/PLC2/bits.db"
export ECP5_TIMING_DB="$bin/../share/trellis/database/ECP5/timing/speed_6/cells.json"
mkdir "$run"
cd "$run"
mkdir tmp proof bitstream
seeds=${SEEDS-6}
[ -n "$seeds" ] || { echo "SEEDS contains no seeds" >&2; exit 2; }
for seed in $seeds; do
    case $seed in ''|*[!0-9]*) echo "invalid seed: $seed" >&2;exit 2;; esac
done
printf '%s\n' $seeds > seeds.txt
{
    lean --version; ocamlc -version; dune --version
    yosys -V; nextpnr-ecp5 --version; verilator --version
} > versions.txt 2>&1
lean "$root/research/Contract.lean"
lean "$root/research/NativeCells.lean"
lean "$root/research/Placement.lean"
python3 -B - <<'PY'
from pathlib import Path
Path('fixture.mem').write_text(''.join(f'{15+3*k:016x}\n' for k in range(8192)))
PY
cp "${image:-fixture.mem}" balances.mem
export DUNE_BUILD_DIR="$run/dune"
hc="$root/fpga/hardcaml"
dune exec --root "$hc" src/emit.exe -- "$run/balances.mem" > core.v
dune exec --root "$hc" proof/emit_proofs.exe -- "$run/proof" > proof/proof-model.v
python3 -B "$root/fpga/test/simulate-ebr.py" "$models" > sim-primitives.v

simulate() {
    verilator --cc --exe --build -Wno-WIDTHEXPAND -Wno-PINMISSING -Wno-SPECIFYIGN --top-module ca_stripe_ingress -j 2 \
        -I"$models" "$1" sim-primitives.v "$root/fpga/test/test-pipeline.cpp" > "$2"
}
simulate core.v simulate.log
obj_dir/Vca_stripe_ingress balances.mem no-poke > image-trace.log
cat image-trace.log
if ! cmp -s fixture.mem balances.mem; then
    # Arbitrary caller balances are legal. Use a separate known, non-poked
    # image to exercise successful debit/reset coverage even with an all-zero caller image.
    dune exec --root "$hc" src/emit.exe -- "$run/fixture.mem" > test-fixture.v
    simulate test-fixture.v fixture-simulate.log
fi
obj_dir/Vca_stripe_ingress fixture.mem traffic > trace.log
cat trace.log
yosys -Q -T -l synth.log -p 'read_verilog core.v; synth_ecp5 -top ca_stripe_ingress -json packed.json' >/dev/null
python3 -B "$root/fpga/test/check-image.py" packed.json balances.mem
nextpnr-ecp5 --25k --package CABGA381 --speed 6 --freq 250 --out-of-context \
    --json packed.json --pack-only --write unplaced.json > pack.log 2>&1
python3 -B "$root/fpga/ecp5/prepare.py" unplaced.json "$root/fpga/ecp5/floorplan.json"

prove() (
    cd "$run/proof"
    label=$1;netlist=$2;shift 2
    python3 -B "$root/fpga/formal/verify-transition.py" "$netlist" "$models" "$@" > "$label.roles.log"
    yosys -Q -T -l "$label.sat.log" -p 'read_verilog -sv proof-model.v logic.v miter.v; prep -top native_miter -flatten; opt; check -assert; sat -verify -prove match 1' >/dev/null
    grep 'SAT proof finished - no model found: SUCCESS!' "$label.sat.log"
)
prove mapped "$run/packed.json"
first=
for seed in $seeds; do
    nextpnr-ecp5 --25k --package CABGA381 --speed 6 --freq 250 --out-of-context \
        --timing-allow-fail --detailed-timing-report --seed "$seed" --json packed.json \
        --pre-place "$root/fpga/ecp5/place.py" --report "seed$seed.report.json" \
        --write "seed$seed.routed.json" > "seed$seed.log" 2>&1
    python3 -B "$root/fpga/formal/audit-timing.py" "seed$seed"
    prove "seed$seed" "$run/seed$seed.routed.json" --routed
    [ -n "$first" ] || first="$run/seed$seed.routed.json"
done
(
    cd proof
    for mutation in mode pin ce; do
        python3 -B "$root/fpga/formal/verify-transition.py" "$first" "$models" --routed "--mutate=$mutation" > "$mutation.roles.log"
        yosys -Q -T -l "$mutation.sat.log" -p 'read_verilog -sv proof-model.v logic.v miter.v; prep -top native_miter -flatten; opt; check -assert; sat -prove match 1' >/dev/null
        grep -q 'SAT proof finished - model found: FAIL!' "$mutation.sat.log"
        echo "Rejected mutation: $mutation"
    done
    python3 -B "$root/fpga/formal/bind-observations.py"
    cp "$root/fpga/formal/proof.sby" .
    sby -f proof.sby > induction.log 2>&1
    grep -E 'successful proof by k-induction|DONE \(PASS' induction.log
)
(
    cd bitstream
    # Ordinary unguided place-and-route, only for physical serialization
    # validation. OOC placement and its timings are neither used nor claimed.
    nextpnr-ecp5 --25k --package CABGA381 --speed 6 --freq 250 --timing-allow-fail \
        --lpf-allow-unconstrained --seed 1 --json "$run/packed.json" \
        --textcfg functional.config --write functional.routed.json > pnr.log 2>&1
    ecppack functional.config functional.bit
    ecpunpack functional.bit decoded.config
    python3 -B "$root/fpga/formal/check-bitstream.py"
)
