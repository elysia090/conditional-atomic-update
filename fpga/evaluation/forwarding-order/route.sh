#!/bin/sh
set -eu
[ "$#" -eq 3 ]
this=$(cd "$(dirname "$0")" && pwd)
a="$this/adopted-224a6c5/fpga"
bin=$(cd "${OSS_CAD_BIN:?set OSS_CAD_BIN}" && pwd)
export HOME="$this/home" XDG_CONFIG_HOME="$this/home/.config" TMPDIR="$this/tmp"
run=$1; layout=$2; n=$3
cd "$this/$run"
case "$layout" in
 adopted) script="$a/ecp5/place.py";;
 free) script=;;
 row26|row27) export CA_PLACEMENT="$this/$layout-anchor.json";script="$this/control-place.py";;
 *) exit 2;;
esac
if [ -n "$script" ]; then set -- --pre-place "$script";else set --;fi
"$bin/nextpnr-ecp5" --25k --package CABGA381 --speed 6 --freq 250 --out-of-context --timing-allow-fail \
 --detailed-timing-report --seed "$n" --json packed.json "$@" --report "$layout-$n.report.json" \
 --write "$layout-$n.routed.json" > "$layout-$n.log" 2>&1
grep 'Max frequency' "$layout-$n.log"|tail -1
