"""Bind emitted named observations to Yosys formal values at the clock edge."""
from pathlib import Path

ports = [
    ('watched', 13, 'anyconst'), ('other_row', 64, 'anyseq'),
    ('slot_valid', 1, 'anyseq'), ('slot_key', 13, 'anyseq'), ('slot_amount', 64, 'anyseq'),
]
checks = Path('assertions.txt').read_text().splitlines()
assert len(checks)==15 and len(set(checks))==len(checks)
pins = ['clk', 'reset', *(name for name,width,kind in ports), *checks]
with Path('proof.v').open('w') as out:
    print('module proof(input clk);', file=out)
    for name,width,kind in ports:
        print(f'(* {kind} *) wire [{width-1}:0] {name};', file=out)
    print('(* anyseq *) wire reboot; reg reset = 1; always @(posedge clk) reset <= reboot;', file=out)
    for name in checks:
        print(f'wire {name}; always @(posedge clk) assert ({name});', file=out)
    print('ca_watched model('+','.join(f'.{p}({p})' for p in pins)+'); endmodule', file=out)
