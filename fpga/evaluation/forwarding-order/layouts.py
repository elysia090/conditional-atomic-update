"""Predeclared comparator layouts. Role-map carry chains rather than unstable auto names."""
import json,re
from pathlib import Path

def read(p): return json.loads(Path(p).read_text())
def wr(p,d): Path(p).write_text(json.dumps(d,indent=1,sort_keys=True)+'\n')
ref=read('adopted-run/unplaced.json')['modules']['top']['cells']
base=read('base-run/unplaced.json')['modules']['top']['cells']
published=read('adopted-224a6c5/fpga/ecp5/floorplan.json')
p='core.b[0].unit.'
rams=[p+f'store.mem.0.{k}' for k in range(32)]

def chain(cells,at):
 c={n:a['connections'] for n,a in cells.items() if a['parameters'].get('MODE')=='CCU2'}
 drivers={b:n for n,a in c.items() for b in a['FCO']}
 sinks={b:n for n,a in c.items() for b in a['FCI']}
 cur=at
 while p_:=c[cur]['FCI']:
  if p_[0] not in drivers:break
  cur=drivers[p_[0]]
 seq=[cur]
 while out:=c[seq[-1]]['FCO']:
  if out[0] not in sinks:break
  seq.append(sinks[out[0]])
 assert at in seq and len(set(seq))==len(seq)
 return seq

def graft(label,ref_member):
 r=chain(ref,p+ref_member); b=chain(base,p+label)
 assert len(r)==len(b),(r,b)
 assert all(n in published for n in r)
 return {n:published[m] for n,m in zip(b,r)}

carry=graft('arithmetic.pair[0].gate$CCU2_COMB0','cold.pair[0].gate$CCU2_COMB0')
ce=graft('ctl.gate.pair[0].gate$CCU2_COMB0','ctl.gate.pair[0].gate$CCU2_COMB0')
assert len(carry)==70 and len(ce)==14
same={n:published[n] for n in rams}
rowmap=same|carry|ce
assert len(set(rowmap.values()))==len(rowmap)

def xy(bel):
 m=re.match(r'X(\d+)/Y(\d+)/',bel);assert m,bel
 return tuple(map(int,m.groups()))
sites=sorted(same.values(),key=lambda b:(xy(b),b))
depthslice=[xy(carry[p+f'arithmetic.pair[{k}].gate$CCU2_COMB0'])[0] for k in range(32)]
# Deterministically optimize a simple bottleneck geometry proxy. Weight the
# serial carry suffix of early pairs; shorter air distance breaks only ties.
# These costs choose a layout to TRY, and are not timing evidence.
cost=[[70*abs(x-depthslice[k])+55*abs(y-27)+40*(64-2*k) for x,y in map(xy,sites)] for k in range(32)]
def match(bound):
 alloc={}
 def find(k,seen):
  for j in sorted(range(32),key=lambda j:(cost[k][j],j)):
   if cost[k][j]>bound or j in seen:continue
   seen.add(j)
   if j not in alloc or find(alloc[j],seen):
    alloc[j]=k;return True
  return False
 if all(find(k,set()) for k in range(32)):return {k:sites[j] for j,k in alloc.items()}
thresholds=sorted({d for c in cost for d in c})
lo,hi=0,len(thresholds)-1
while lo<hi:
 mid=(lo+hi)//2
 if match(thresholds[mid]):hi=mid
 else:lo=mid+1
assignment=match(thresholds[lo]); assert assignment and len(assignment)==32
print('row27 weighted geometry threshold (ranking only):',thresholds[lo])
repack={n:assignment[k] for k,n in enumerate(rams)}
carry27={n:b.replace('/Y26/','/Y27/') for n,b in carry.items()}
assert all(carry27[n]!=carry[n] for n in carry)
row27=repack|carry27|ce
assert len(set(row27.values()))==len(row27)

# Each direct-DI DFF belongs to the corresponding carry LUT's packing cluster.
# If prebinding the carry chain, also prebind all its attached DFFs. Otherwise
# fixed cluster children are skipped by the built-in placer as unbound.
def add_local_capture(m):
 driver={b:n for n,c in base.items() for b in c['connections'].get('F',[]) if 'F' in c['port_directions'] and c['port_directions']['F']=='output'}
 result=dict(m)
 locals_=[]
 for n,c in base.items():
  if c['type']!='TRELLIS_FF' or c['parameters']['SD'].strip()!='1':continue
  di=c['connections'].get('DI',[])
  if len(di)!=1:continue
  parent=driver.get(di[0])
  if parent not in carry:continue
  where=m[parent]
  assert '/SLICE' in where and where[-3:-1]=='.K',(n,where)
  locals_.append(n)
  result[n]=where[:-2]+'FF'+where[-1]
 assert len(locals_)==65 and len(set(result.values()))==len(result)
 return result
rowmap=add_local_capture(rowmap)
row27=add_local_capture(row27)

des=read('base-run/placement.json')
for name,m,region in [('free',{},False),('row26',rowmap,True),('row27',row27,True)]:
 wr(name+'-anchor.json',{'fixed':m,'region':region})
