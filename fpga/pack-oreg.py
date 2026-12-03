import sys,json,re,collections
h=1;s=json.load(open('mapped.json'));m=s['modules']['ca_stripe_ingress'];cs=m['cells'];ns=m['netnames']
ram=sorted((n for n,x in cs.items() if x['type']=='DP16KD'));assert len(ram)==32*h,ram
used=[set()for _ in range(h)]
sinks=collections.defaultdict(list);outs={b for p in m['ports'].values() if p['direction']=='output' for b in p['bits']};dups=set()
for n,c in cs.items():
 for p,v in c['connections'].items():
  if c['port_directions'][p]=='input':
   for b in v:
    if isinstance(b,int):sinks[b].append((n,p))
rem=set();groups=[]
for n in ram:
 hit=re.search(r'b\[(\d+)\]\.unit\.store\.mem\.0\.(\d+)$',n);assert hit,n;j,a=map(int,hit.groups());groups.append((j,a))
 c=cs[n];p=c['parameters'];q=c['connections']
 assert p['REGMODE_A']==p['REGMODE_B']=='NOREG' and p['GSR']=='DISABLED' and int(p['DATA_WIDTH_A'],2)==int(p['DATA_WIDTH_B'],2)==2
 assert q['CLKA']==q['CLKB'] and q['OCEB']==['1'] and q['RSTB']==q['WEB']==['0']
 assert not any(isinstance(b,int) and (b in outs or b in sinks) for k,v in q.items() if k.startswith('DOA') for b in v)
 aliases=['core.b['+str(j)+'].unit.'+x for x in ('raw','store.q','cold.a','cold.aa')]; cand=[set(ns[name]['bits']) for name in aliases if name in ns];assert cand and all(x==cand[0] for x in cand);expect=cand[0]
 for k,v in q.items():
  if not k.startswith('DOB') or not v or v[0] not in sinks:continue
  b=v[0];assert b not in outs;[(fn,fp)]=sinks[b];f=cs[fn];fq=f['connections'];fa=f['parameters']
  assert fp=='DI' and fn not in rem and f['type']=='TRELLIS_FF' and fq['CLK']==q['CLKB'] and fq['LSR']==['0'] and fq['DI']==[b] and fq['Q'][0] in expect and fq['Q'][0] not in used[j]
  assert fa['CEMUX'].strip()=='1' and fa['GSR']=='DISABLED' and fa['CLKMUX']=='CLK'
  rem.add(fn);used[j].add(fq['Q'][0]);q[k]=fq['Q']
 p['REGMODE_B']='OUTREG';p['WRITEMODE_A']=p['WRITEMODE_B']='NORMAL'
assert sorted(groups)==[(j,i)for j in range(h) for i in range(32)]
assert len(rem)==64*h and all(len(x)==64 for x in used),[len(x)for x in used]
for n in rem:del cs[n]
json.dump(s,open('packed.json','w'));print('verified',h,'homes',len(ram),'x2 OUTREG, external FF absorbed',len(rem),collections.Counter(c['type'] for c in cs.values()))
