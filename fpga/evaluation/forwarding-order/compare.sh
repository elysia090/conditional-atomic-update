#!/bin/sh
# Optional controlled experiment; not called by the production reproduction.
set -eu
[ "$#" = 2 ] || { echo "usage: $0 OSS_CAD_BIN ABSENT_RUN_DIRECTORY" >&2; exit 2; }
bin=$(cd "$1" && pwd)
here=$(cd "$(dirname "$0")" && pwd)
fpga=$(cd "$here/../.." && pwd)
run=$(realpath "$2")
mkdir "$run"; cd "$run"; mkdir tmp proof proposed fused ordinary
export PATH="$bin:$PATH" PYTHONDONTWRITEBYTECODE=1
export DUNE_BUILD_DIR="$run/dune" TMPDIR="$run/tmp"
export ECP5_TIMING_DB="$bin/../share/trellis/database/ECP5/timing/speed_6/cells.json"
models="$bin/../share/yosys/lattice"
hc="$fpga/hardcaml"
python3 -B - <<'PY'
from pathlib import Path
Path('balances.mem').write_text(''.join(f'{15+3*k:016x}\n' for k in range(8192)))
PY
dune exec --root "$hc" proof/emit_proofs.exe -- "$run/proof" > proof/proof-model.v
prove() (
    cd "$arm/proof"
    label=$1;netlist=$2;shift 2
    python3 -B "$fpga/formal/verify-transition.py" "$netlist" "$models" "$@" > "$label.roles.log"
    yosys -Q -T -l "$label.sat.log" -p 'read_verilog -sv proof-model.v logic.v miter.v; prep -top native_miter -flatten; opt; check -assert; sat -verify -prove match 1' >/dev/null
)
for arm in proposed fused ordinary; do
    (
        cd "$arm"
        if [ "$arm" = proposed ]; then
            dune exec --root "$hc" src/emit.exe -- "$run/balances.mem" > core.v
        else
            dune exec --root "$hc" controls/emit_control.exe -- "$arm" "$run/balances.mem" > core.v
        fi
        yosys -Q -T -l synth.log -p 'read_verilog core.v; synth_ecp5 -top ca_stripe_ingress -json packed.json' >/dev/null
        if [ "$arm" = proposed ]; then
            python3 -B "$fpga/test/check-image.py" packed.json "$run/balances.mem"
        else
            python3 -B - "$run/proposed/packed.json" packed.json <<'PYIMG'
import json,sys
ref,got=(json.load(open(f))['modules']['ca_stripe_ingress']['cells'] for f in sys.argv[1:])
for i in range(32):
    b=f'ram_{i}'
    for j in range(64):
        p=f'INITVAL_{j:02X}'
        assert ref[b]['parameters'][p]==got[b]['parameters'][p],(b,p)
print('Same exact native memory image as proposed arm')
PYIMG
        fi
        nextpnr-ecp5 --25k --package CABGA381 --speed 6 --freq 250 --out-of-context \
            --json packed.json --pack-only --write unplaced.json > pack.log 2>&1
        if [ "$arm" = proposed ]; then
            python3 -B "$fpga/ecp5/prepare.py" unplaced.json "$fpga/ecp5/floorplan.json"
        else
            python3 -B "$here/control-layout.py" "$arm" "$run/proposed"
        fi
        mkdir proof
        cp "$run/proof/"roles.tsv "$run/proof/"proof-model.v proof/
    )
    prove mapped "$run/$arm/packed.json"
done
for seed in 463 467 479 487 491 499; do
    pids=
    for arm in ordinary fused proposed; do
        (
            (
                cd "$arm"
            nextpnr-ecp5 --25k --package CABGA381 --speed 6 --freq 250 --out-of-context \
                --timing-allow-fail --detailed-timing-report --seed "$seed" --json packed.json \
                --pre-place "$fpga/ecp5/place.py" --report "seed$seed.report.json" \
                --write "seed$seed.routed.json" > "seed$seed.log" 2>&1
            )
            prove "seed$seed" "$run/$arm/seed$seed.routed.json" --routed
            python3 -B "$fpga/formal/audit-timing.py" "$arm/seed$seed" > "$arm/seed$seed.audit.log"
        ) &
        pids="$pids $!"
    done
    for pid in $pids; do wait "$pid"; done
    for arm in ordinary fused proposed; do cat "$arm/seed$seed.audit.log"; done
done
