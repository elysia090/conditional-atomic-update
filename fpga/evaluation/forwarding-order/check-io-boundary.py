"""Prove the named packed cut is anchored to the real top-level age/bit ordering."""
import json,sys
from pathlib import Path

doc=json.loads(Path(sys.argv[1]).read_text())['modules']['top']
conventional=sys.argv[2]=='conventional'
cells=doc['cells']; ports={k:v['bits'] for k,v in doc['ports'].items()}
names={k:v['bits'][0] for k,v in doc['netnames'].items() if len(v['bits'])==1}
driver={b:(n,p) for n,c in cells.items() for p,dd in c['port_directions'].items() if dd=='output' for b in c['connections'][p]}
p='core.b[0].unit.'
clock,reset=ports['clk'],ports['reset']
def prev(q,resettable=False):
 n,pin=driver[q]; c=cells[n]; s=c['parameters'];c_=c['connections']
 assert c['type']=='TRELLIS_FF' and pin=='Q' and c_['CLK']==clock
 assert s['CLKMUX']=='CLK' and s['CEMUX'].strip()=='1' and s['GSR']=='DISABLED'
 assert s.get('LSRMODE','LSR')=='LSR' and s['LSRMUX']=='LSR'
 assert not s.get('SRMODE','LSR_OVER_CE').startswith('ASYNC')
 if resettable:
  assert c_.get('LSR',[])==reset and s['REGSET']=='RESET' and s['SRMODE']=='LSR_OVER_CE'
 else:
  assert not c_.get('LSR',[])
 [b]=c_['DI' if s['SD'].strip()=='1' else 'M']
 return b
rams=[cells[p+f'store.mem.0.{i}']['connections'] for i in range(32)]
for i,k in enumerate(ports['slot_key'],1):
 rs={r[f'ADB{i}'][0] for r in rams};ws={r[f'ADA{i}'][0] for r in rams}
 assert len(rs)==len(ws)==1
 [r]=rs; [w]=ws
 assert prev(r)==k and prev(prev(prev(w)))==r,(i,r,w)
for i,x in enumerate(ports['slot_amount']):
 b=names[p+(f'arithmetic.hh[{i}]' if conventional else f'prev.h[{i}]')]
 assert prev(prev(prev(b)))==x,(i,b,x)
 # The adopted cold and hot lanes use precisely the same amount word.
 if not conventional:
  name=p+f'cold.pair[{i//2}].gate$CCU2_COMB{i%2}'
  assert any(b in cells[name]['connections'][pin] for pin in 'ABCD'),(i,b,name)
v1=names['core.v1'];v0=names['core.v0'];pv=names['pv']
assert prev(v1,True)==v0 and prev(v0,True)==pv and prev(pv,True)==ports['slot_valid'][0]
[rv]=ports['result_valid'];logic=prev(rv)
n,q=driver[logic];c=cells[n]
assert c['type']=='TRELLIS_COMB' and q=='F' and not c['parameters'].get('MODE')
ins=[c['connections'].get(s,[]) for s in 'ABCD']
assert sorted(i[0] for i in ins if i)==sorted([v1,reset[0]])
init=int(c['parameters']['INITVAL'],2)
for valid in range(2):
 for rst in range(2):
  vs={v1:valid,reset[0]:rst}
  ii=sum((vs[inside[0]] if inside else 1)<<k for k,inside in enumerate(ins))
  assert ((init>>ii)&1)==(valid and not rst)
print('boundary PASS: all key/address and amount bit ages, registered valid/reset, no added stage')
