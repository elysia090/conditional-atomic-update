"""Shared EBR/CE layout; fuse/control only pins arithmetic where roles agree."""
from pathlib import Path
import sys

fpga=Path(__file__).resolve().parents[2]
sys.path.insert(0,str(fpga/'ecp5'))
from prepare import read,write,bits,role_chain,regions

arm,proposed=sys.argv[1:3]
src=Path(proposed)
a=read(src/'unplaced.json')['modules']['top']['cells']
pa=read(src/'map.json')
c=read('unplaced.json')['modules']['top']['cells']
r=regions(c)
fixed={n:pa[n] for n in r['ebr']}

def shared_row(from_role,to_role,halves):
    origin=role_chain(a,from_role+'$CCU2_COMB0')
    dest=role_chain(c,to_role+'$CCU2_COMB0')
    assert len(origin)==len(dest)==halves
    return {v:pa[u]for u,v in zip(origin,dest)}

fixed.update(shared_row('ce_pair_0','ce_pair_0',14))
if arm=='fused':
    carry=shared_row('cold_0','selected_0',70)
    fixed.update(carry)
    sums={b:n for n in carry for b in bits(c[n],'F')}
    captures={}
    for n,cell in c.items():
        d=bits(cell,'DI')
        if cell['type']!='TRELLIS_FF' or cell['parameters']['SD'].strip()!='1' or len(d)!=1:
            continue
        if d[0] not in sums:
            continue
        bel=carry[sums[d[0]]]
        assert bel[-3:-1]=='.K'
        captures[n]=bel[:-2]+'FF'+bel[-1]
    assert len(captures)==65
    fixed.update(captures)
else:
    assert arm=='ordinary'
assert len(fixed)==len(set(fixed.values()))==(181 if arm=='fused' else 46)
write('map.json',fixed)
write('placement.json',r)
