#!/bin/sh
set -eu
case $# in 2);;*) echo "usage: $0 OSS_CAD_BIN COMPLETED_RUN_DIRECTORY" >&2; exit 2;; esac
bin=$(cd "$1" && pwd);run=$(cd "$2" && pwd);src=$(cd "$(dirname "$0")" && pwd)
export ECP5_MODELS=$(cd "$bin/../share/yosys/ecp5" && pwd)
export ECP5_BITS_DB=$(cd "$bin/../share/trellis/database/ECP5/tiledata/PLC2" && pwd)/bits.db
export PATH="$bin:$PATH"
mkdir "$run/verify";cd "$run/verify"
mutation_route=
for n in ${SEEDS:-1 2 3 4 5 6 7 8 9 10 11 12};do
 route="$run/seed$n.routed.json"
 python3 -B "$src/formal/check-routed.py" "$route" miter.v
 yosys -Q -T -l "seed$n.sat.log" -p 'read_verilog -sv formal_models.v miter.v; prep -top packed_miter -flatten; sat -seq 2 -prove-skip 1 -prove match 1 -verify' >/dev/null
 grep 'SAT proof finished - no model found: SUCCESS!' "seed$n.sat.log"
 if [ -z "$mutation_route" ]; then mutation_route=$route; fi
done
[ -n "$mutation_route" ] || { echo "SEEDS contains no seeds" >&2; exit 2; }
for mut in mode pin ce;do
 python3 -B "$src/formal/check-routed.py" "$mutation_route" miter.v "$mut"
 yosys -Q -T -l "$mut.sat.log" -p 'read_verilog -sv formal_models.v miter.v; prep -top packed_miter -flatten; sat -seq 2 -prove-skip 1 -prove match 1' >/dev/null
 grep 'SAT proof finished - model found: FAIL!' "$mut.sat.log" >/dev/null
 echo "Rejected mutation: $mut"
done
# Construct the observed candidate from the same production source. Reject even fuzzy hunks.
patch --quiet --fuzz=0 --output=proofview.sv "$src/rtl/conditional-update.sv" "$src/formal/watch-row.patch"
cp "$src/formal/proof.sv" "$src/formal/proof.sby" .
sby -f proof.sby >full.log 2>&1
grep -E 'successful proof by k-induction|DONE \(PASS' full.log
# A distinct, ordinary non-OOC placement materializes a real bitstream. Do not program it:
# unconstrained package I/O assignments are only for verifying the final serialized metadata.
mkdir bitcheck; cd bitcheck
cp "$run/map.json" "$run/placement.json" .
nextpnr-ecp5 --25k --package CABGA381 --speed 6 --freq 250 --pre-place "$src/ecp5/place.py" --timing-allow-fail --lpf-allow-unconstrained --seed 1 \
 --json "$run/packed.json" --textcfg functional.config --write functional.routed.json >pnr.log 2>&1
ecppack functional.config functional.bit
ecpunpack functional.bit decoded.config
python3 -B "$src/formal/check-bitstream.py"
