#!/bin/sh
set -eu
[ "$#" -eq 3 ] || { echo "usage: $0 OSS_CAD_BIN EXACT_224A6C5_CHECKOUT ABSENT_WORKDIR" >&2;exit 2; }
kit=$(cd "$(dirname "$0")" && pwd)
export OSS_CAD_BIN=$(cd "$1" && pwd)
checkout=$(cd "$2" && pwd)
(cd "$OSS_CAD_BIN/.."; sha256sum --strict -c "$kit/TOOL-SHA256SUMS")
mkdir "$3";cd "$3"
work=$PWD
mkdir adopted-224a6c5 base-run adopted-run proof home tmp
while read -r expected path; do
 [ "$expected" = "$(git hash-object "$checkout/$path")" ] || { echo "wrong reference blob $path" >&2;exit 2; }
 mkdir -p "$(dirname "adopted-224a6c5/$path")"
 cp "$checkout/$path" "adopted-224a6c5/$path"
done <"$kit/ADOPTED-GIT-BLOBS"
for file in build.sh prove.sh route.sh verify-routes.sh check-control-routed.py check-io-boundary.py timing-audit.py layouts.py control-place.py generate.py freeze.py; do cp "$kit/$file" .; done
python3 -B generate.py
sh build.sh baseline.sv base-run >base-build.log 2>&1
sh build.sh adopted-224a6c5/fpga/rtl/conditional-update.sv adopted-run >adopted-build.log 2>&1
sh prove.sh >prove.log 2>&1
mkdir reboot-proof
cp proof/formal_models.v proof/proofview.sv proof/proof.sby reboot-proof/
sed 's/reg reset=1;always @(posedge clk)reset<=0;/reg boot=1;(* anyseq *) reg do_reset;wire reset=boot||do_reset;always @(posedge clk)boot<=0;/' proof/proof.sv >reboot-proof/proof.sv
(
 export PATH="$OSS_CAD_BIN:$PATH" HOME="$work/home" TMPDIR="$work/tmp"
 cd reboot-proof; sby -f proof.sby >full.log 2>&1
 grep 'successful proof by k-induction' full.log
)
python3 -B layouts.py
cp adopted-224a6c5/fpga/ecp5/floorplan.json adopted-run/map.json
for place in free row26 row27; do
 for seed in 401 409 419; do sh route.sh base-run "$place" "$seed"; done
done
python3 -B freeze.py
for seed in 281 293 307 311 331 337; do
 sh route.sh base-run row26 "$seed"
 sh route.sh adopted-run adopted "$seed"
done
sh verify-routes.sh >verify-routes.log 2>&1
python3 -B timing-audit.py "$OSS_CAD_BIN/../share/trellis/database/ECP5/timing/speed_6/cells.json" | tee timing-audit.log
