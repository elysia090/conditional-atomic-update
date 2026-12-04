#!/bin/sh
# Review entry: Lean laws, adopted SV simulation/route, Hardcaml reference.
set -eu
[ "$#" -eq 2 ] || { echo "usage: $0 OSS_CAD_BIN ABSENT_RUN_DIRECTORY" >&2; exit 2; }
here=$(cd "$(dirname "$0")" && pwd)
bin=$(cd "$1" && pwd)
run=$(realpath "$2")
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
lean "$here/research/Contract.lean"
(
  cd "$here/research/hardcaml"
  DUNE_BUILD_DIR="$work/build" dune exec ./forwarded_sum.exe
) > "$work/forwarded_sum.v"
export SEEDS=${SEEDS:-6}
CA_HARDCAML_REF="$work/forwarded_sum.v" "$here/fpga/run.sh" "$bin" "$run"
cp "$work/forwarded_sum.v" "$run/forwarded_sum.v"
CA_HARDCAML_REF="$run/forwarded_sum.v" "$here/fpga/verify.sh" "$bin" "$run"
