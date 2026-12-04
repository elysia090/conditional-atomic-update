"""Account for the complete reported single-clock OOC setup/hold endpoints."""
from pathlib import Path
from collections import Counter, defaultdict, deque
from statistics import median
import json, sys, csv

db=Path(sys.argv[1])
t=json.loads(db.read_text())
limits={}
for model in ('SLOGICB','DP16KD:REGMODE_A=NOREG,REGMODE_B=OUTREG'):
 for arc in t[model]:
  if arc['type']!='SetupHold':continue
  edge,clock=arc['clock']
  assert edge=='posedge'
  k=(model,clock,arc['pin'])
  a=limits.get(k,(float('-inf'),float('-inf')))
  limits[k]=(max(a[0],*arc['setup']),max(a[1],*arc['hold']))

def inspect(report_path,route_path,extra_preload_ports):
 j=json.loads(report_path.read_text()); cells_doc=json.loads(route_path.read_text())['modules']['top']
 cells=cells_doc['cells']; clk=cells_doc['netnames']['clk']
 assert clk['attributes']['ROUTING'].strip()=='' # virtual OOC, not physical board skew
 cb=clk['bits']; assert len(cb)==1
 # Reconstruct which connected physical input pins are reached by a same-clock
 # register output, not a top-level asynchronous ingress/reset or a constant.
 # Pure connectivity is optimistic through combinational cells; equality of
 # sets below also establishes it has not introduced a false endpoint here.
 driven=set(); users=defaultdict(set)
 for n,c in cells.items():
  ds=c['connections']; kind=c['type']
  if kind in ('TRELLIS_FF','DP16KD'):
   assert ds['CLK']==cb if kind=='TRELLIS_FF' else ds['CLKA']==ds['CLKB']==cb
   for p,dd in c['port_directions'].items():
    if dd=='output':driven.update(x for x in ds[p] if isinstance(x,int))
  elif kind=='TRELLIS_COMB':
   for p,dd in c['port_directions'].items():
    if dd=='input':
     for b in ds[p]: users[b].add(n)
  else: assert kind in ('VCC','GND'),kind
 queue=deque(driven)
 while queue:
  b=queue.popleft()
  for n in users[b]:
   c=cells[n]
   for p,dd in c['port_directions'].items():
    if dd=='output':
     for x in c['connections'][p]:
      if isinstance(x,int) and x not in driven:driven.add(x);queue.append(x)
 expected=set()
 for n,c in cells.items():
  if c['type'] not in ('TRELLIS_FF','DP16KD'):continue
  for p,dd in c['port_directions'].items():
   if dd=='input' and p not in ('CLK','CLKA','CLKB') and any(x in driven for x in c['connections'][p]):
    expected.add((n,p))
 endpoints=set(); coverage=Counter(); endpoints_data=[]
 for clocknet in j['detailed_net_timings']:
  assert clocknet['event']=='posedge clk'
  for e in clocknet['endpoints']:
   assert e['event']=='posedge clk'
   n,p=e['cell'],e['port']; ep=(n,p)
   assert ep not in endpoints,ep
   endpoints.add(ep)
   c=cells[n]; kind=c['type']
   if kind=='DP16KD':
    model='DP16KD:REGMODE_A=NOREG,REGMODE_B=OUTREG'
    clock='CLK'+p.rstrip('0123456789')[-1]
    pin=p
    assert c['parameters']['REGMODE_A']=='NOREG' and c['parameters']['REGMODE_B']=='OUTREG'
   else:
    assert kind=='TRELLIS_FF'
    model,clock='SLOGICB','CLK'
    pin={'M':'M0','DI':'DI0'}.get(p,p)
   setup,hold=limits[(model,clock,pin)]
   early,late=e['delay']
   assert 0<=early<=late
   endpoints_data.append((n,p,early-hold/1e3,late+setup/1e3))
   if kind=='DP16KD':
    coverage[''.join(ch for ch in p if ch.isalpha())]+=1
   else:coverage['FF']+=1
 assert expected==endpoints,(expected-endpoints,endpoints-expected)
 assert coverage==Counter({'ADA':416,'ADB':416,'DIA':64,'CEB':32,'WEA':32,'FF':371+extra_preload_ports}),coverage
 low=min(endpoints_data,key=lambda x:x[2])
 high=max(endpoints_data,key=lambda x:x[3])
 assert low[2]>=0
 cpath=j['critical_paths']
 assert len(cpath)==1 and cpath[0]['from']==cpath[0]['to']=='posedge clk'
 steps=cpath[0]['path']
 delays={k:sum(s['delay'] for s in steps if s['type']==k) for k in ('clk-to-q','routing','logic','setup')}
 assert abs(sum(delays.values())-high[3])<2e-5,(sum(delays.values()),high)
 mhz=j['fmax']['clk']['achieved']
 assert j['fmax']['clk']['constraint']==250 and abs(1000/mhz-high[3])<2e-5
 counts=Counter((c['type'],'carry' if c['parameters'].get('MODE')=='CCU2' else 'logic') for c in cells.values())
 comb,carry=counts['TRELLIS_COMB','logic'],counts['TRELLIS_COMB','carry']
 ff,ebr=counts['TRELLIS_FF','logic'],counts['DP16KD','logic']
 assert (comb+carry,ff,ebr)==tuple(j['utilization'][k]['used'] for k in ('TRELLIS_COMB','TRELLIS_FF','DP16KD'))
 stage=steps[0]['from']; dest=steps[-1]['to']
 family={'base':'cold_mux' if stage['port'].startswith('DOB') else 'other',
         'adopted':'cold_fused' if stage['port'].startswith('DOB') else 'hot_M' if dest['port']=='M' else 'other'}['adopted' if extra_preload_ports else 'base']
 name=lambda d:f"{d['cell']}:{d['port']}@{d['loc'][0]},{d['loc'][1]}"
 return dict(mhz=mhz,period_ns=high[3],response_ns=2*high[3],setup_slack_at_250_ns=4-high[3],min_hold_slack_ns=low[2],
  min_hold_endpoint=f"{low[0]}:{low[1]}",clocked_endpoints=len(endpoints),critical_family=family,source=name(stage),sink=name(dest),
  tcq_ns=delays['clk-to-q'],routing_ns=delays['routing'],logic_ns=delays['logic'],setup_ns=delays['setup'],
  lut4=comb,carry=carry,comb=comb+carry,ff=ff,ebr=ebr,dsp=0)

results=[]
for seed in json.loads(Path('FROZEN.json').read_text())['holdout']:
 for run,prefix,extra in [('base-run','row26',0),('adopted-run','adopted',130)]:
  name=Path(run,f'{prefix}-{seed}')
  data=inspect(Path(str(name)+'.report.json'),Path(str(name)+'.routed.json'),extra)
  results.append(dict(seed=seed,arm=('adopted' if extra else 'conventional'),**data))
with Path('holdout.csv').open('w') as f:
 w=csv.DictWriter(f,results[0].keys(),lineterminator="\n")
 w.writeheader()
 for r in results:w.writerow({k:(f'{v:.6f}' if isinstance(v,float) else v) for k,v in r.items()})
for arm in ('conventional','adopted'):
 z=[x for x in results if x['arm']==arm]; n=sorted(x['mhz'] for x in z)
 print(arm,'MHz median/min/max',median(n),n[0],n[-1])
 print('response median',median(x['response_ns'] for x in z), 'max',max(x['response_ns'] for x in z))
 print('clocked endpoints',z[0]['clocked_endpoints'],'min hold',min(x['min_hold_slack_ns'] for x in z),'worst setup at 250',min(x['setup_slack_at_250_ns'] for x in z),'ns')
 print('criticals',dict(Counter(x['critical_family'] for x in z)))
