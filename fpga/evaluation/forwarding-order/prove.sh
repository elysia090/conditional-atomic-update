#!/bin/sh
set -eu
this=$(cd "$(dirname "$0")" && pwd)
a="$this/adopted-224a6c5/fpga"
bin=$(cd "${OSS_CAD_BIN:?set OSS_CAD_BIN}" && pwd)
export ECP5_MODELS=$(cd "$bin/../share/yosys/ecp5" && pwd)
export HOME="$this/home" XDG_CONFIG_HOME="$this/home/.config" TMPDIR="$this/tmp"
export PATH="$bin:$PATH"
cd "$this/proof"
cp "$a/formal/proof.sv" "$a/formal/proof.sby" .
python3 -B - <<'PY'
from pathlib import Path
from os import environ
def mod(f,n):
 s=Path(environ['ECP5_MODELS'],f).read_text(); a=s.index('module '+n+'('); b=s.index('endmodule',a)+len('endmodule')
 return s[a:b]
s='\n'.join(mod(f,n) for f,n in [('common_sim.vh','LUT4'),('common_sim.vh','LUT2'),('ccu2c_sim.vh','CCU2C'),('common_sim.vh','TRELLIS_FF')])
Path('formal_models.v').write_text(s.replace('initial Q = srval;', '/* current state unconstrained */'))
PY
sby -f proof.sby >full.log 2>&1
grep -E 'successful proof by k-induction|DONE \(PASS' full.log
