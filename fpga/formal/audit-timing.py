"""Enumerate and audit all single-domain physical endpoints in a placed route."""
import collections, json, sys
from register_roles import load,outputs
from os import environ
pinned=json.load(open(environ['ECP5_TIMING_DB']))
models=('SLOGICB','DP16KD:REGMODE_A=NOREG,REGMODE_B=OUTREG')
limits={}
for model in models:
    for arc in pinned[model]:
        if arc['type']!='SetupHold':continue
        edge,clock=arc['clock'];assert edge=='posedge'
        key=(model,clock,arc['pin'])
        a=limits.get(key,(float('-inf'),float('-inf')))
        limits[key]=(max(a[0],*arc['setup']),max(a[1],*arc['hold']))

def analyze(stem):
    m=load(stem+'.routed.json'); d=json.load(open(stem+'.report.json'));s=m['cells']; drv=outputs(s)
    inputs={b:p for p,x in m['ports'].items() if x['direction']=='input' and p!='clk' for b in x['bits']}
    need={}; direct=collections.Counter()
    for n,c in s.items():
        typ=c['type'];p=c['parameters']
        if typ=='DP16KD':
            ports=['WEA','CEB','DIA0','DIA1']+[f'AD{p}{i}'for p in 'AB' for i in range(1,14)]
        elif typ=='TRELLIS_FF':
            sd=p['SD'].strip()
            ports=['DI'if sd=='1'else'M','LSR']
            if p.get('LSRMODE')=='PRLD':
                assert sd=='1',n
                ports+=['M']
            if p['CEMUX'].strip() not in ('0','1'):ports+=['CE']
        else:continue
        for port in ports:
            a=c['connections'].get(port,[])
            if not a:continue
            [b]=a
            if b in inputs:direct[inputs[b]]+=1;continue
            if not isinstance(b,int) or s[drv[b][0]]['type'] in ('GND','VCC'):continue
            need[n,port]='register_'+port if typ=='TRELLIS_FF' else port[:3]
    got={}; groups=collections.defaultdict(list)
    for n in d['detailed_net_timings']:
        for e in n['endpoints']:
            assert n['event']==e['event']=='posedge clk'
            key=(e['cell'],e['port']); lo,hi=(round(x*1000)for x in e['delay'])
            assert key not in got
            nm,p=key; model,clk,pin=models[0],'CLK',{'M':'M0','DI':'DI0'}.get(p,p)
            if s[nm]['type']=='DP16KD':
                model,clk,pin=models[1],'CLK'+p.rstrip('0123456789')[-1],p
            setup,hold=limits[(model,clk,pin)]
            got[key]=(lo-hold,hi+setup)
    assert set(got)==set(need),(stem,'unexpected',sorted(set(got)-set(need))[:12],'absent',sorted(set(need)-set(got))[:12])
    for k,arm in need.items():groups[arm].append(got[k])
    assert direct['slot_key']==13 and direct['slot_amount']==64 and direct['slot_valid']==1 and set(direct)<={'slot_key','slot_amount','slot_valid','reset'}
    assert min(v[0]for v in got.values())>=0
    max_ps=max(v[1] for v in got.values()); f=d['fmax']['clk']['achieved'];p=d['critical_paths'][0]['path']
    costs=collections.Counter()
    for a in p:costs[a['type']]+=round(a['delay']*1000)
    assert sum(costs.values())==max_ps==round(1e6/f),(stem,costs,max_ps)
    print(stem,f'{f:.3f}MHz {max_ps}ps',len(got),'same-clock,',dict(direct),'direct external;',
          [k for k,v in got.items()if v[1]==max_ps],dict(costs))
    print('ARM upper ps',dict(sorted((k,max(v[1]for v in es)) for k,es in groups.items())),'min hold ps',min(x[0]for x in got.values()))
for p in sys.argv[1:]:analyze(p)
