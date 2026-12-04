"""Finite no-forward timing audit. No P&R, traces and bandwidth are synthetic."""
from dataclasses import dataclass
from statistics import median
from math import ceil
import random,csv,itertools,json
from pathlib import Path

@dataclass(frozen=True)
class Request:
 t:int
 key:int
 amount:int

@dataclass(frozen=True)
class Issued:
 t:int
 r:Request
 ok:bool
 nextword:int

def sequential(reqs, initial):
 rows=list(initial)
 outcome=[]
 for r in reqs:
  s=rows[r.key];ok=s>=r.amount
  if ok: rows[r.key]=s-r.amount
  outcome.append(ok)
 return rows,outcome

def compact(reqs,initial):
 r,oracle=sequential(reqs,initial)
 keys={};out=[];prev=-1
 for req,ok in zip(reqs,oracle):
  t=max(prev+1,req.t,keys.get(req.key,0) if req.amount else 0)
  if req.amount:keys[req.key]=t+(4 if ok else 3)
  out.append((t,ok))
  prev=t
 return out,r

def event(reqs,initial):
 """Read issue at t, answer at t+2, successful positive write at t+3.
 The order of events at an edge matters: only clocks strictly before the
 candidate edge resolve a rejection in time for admission at that edge.
 """
 rows=list(initial); active=[];q=[];results=[];i=0;t=0
 while i<len(reqs) or active:
  writes=[e for e in active if e.t+3==t and e.ok and e.r.amount]
  assert len(writes)<=1
  if i<len(reqs):
   r=reqs[i]; hazard=False
   if r.amount:
    for h in active:
     if h.r.amount and h.r.key==r.key:
      age=t-h.t
      assert 1<=age<=3
      # h.ok is unknown to dispatch until the answer has gone through FF.
      hazard|=(age<=2 or h.ok)
   if r.t<=t and not hazard:
    if r.amount:assert not any(e.r.key==r.key for e in writes)
    s=rows[r.key]; ok=r.amount==0 or s>=r.amount
    active.append(Issued(t,r,ok,s-r.amount if ok else s))
    q.append((t,ok));i+=1
  for w in writes:
   assert rows[w.r.key]==w.nextword+w.r.amount
   rows[w.r.key]=w.nextword
  for a in active:
   if a.t+2==t:results.append(a.ok)
  # Zero never creates a data hazard and no longer needs its slot after answer.
  active=[h for h in active if t<h.t+3]
  t+=1
 assert results==[x[1] for x in q]
 return q,rows

def req(seq):
 return [Request(t,k,x) for t,(k,x) in enumerate(seq)]

def stat(name,tx,rows):
 a,m=compact(tx,rows); b,r=event(tx,rows)
 end,flags=sequential(tx,rows)
 assert a==b and m==r==end and flags==[ok for t,ok in a],name
 wait=[t-r.t for r,(t,_) in zip(tx,a)]
 lat=sorted(x+2 for x in wait)
 return dict(trace=name,requests=len(tx),accepted=sum(flags),stall_cycles=a[-1][0]+1-len(a),
  admit_rate=(len(a)-1)/(a[-1][0]-a[0][0]), first_result_cycles=wait[0]+2,
  median_offer_to_result_cycles=median(lat),p99_offer_to_result_cycles=lat[ceil(.99*len(lat))-1],
  max_offer_to_result_cycles=lat[-1],end_inflight_lag_cycles=wait[-1],
  max_queue=len(a)-sum(1 for t,_ in a if t<=tx[-1].t))

D=2**64-1
cases={
 '64 all success, same key':(req((0,1) for _ in range(64)),[D]),
 '64 all reject, same key':(req((0,1) for _ in range(64)),[0]),
 '64 success/reject alternating, same key':(req((0,1 if n%2==0 else D) for n in range(64)),[D-1]),
 '64 success/zero alternating, same key':(req((0,1 if n%2==0 else 0) for n in range(64)),[D]),
 '256 success, 2-key round-robin':(req((n%2,1) for n in range(256)),[D]*2),
 '256 success, 3-key round-robin':(req((n%3,1) for n in range(256)),[D]*3),
 '256 success, 4-key round-robin':(req((n%4,1) for n in range(256)),[D]*4),
}
rng=random.Random(17313)
cases['65536 success, IID uniform 8192 keys']=(req((rng.randrange(8192),1) for _ in range(65536)),[D]*8192)
cases['65536 success, IID 90% designated hot key']=(req((0 if rng.random()<.9 else rng.randrange(1,8192),1) for _ in range(65536)),[D]*8192)
records=[stat(k,*v) for k,v in cases.items()]
# Exhaust slack/zero/tag combinations on small states, plus randomized bubbles.
ex=0
for initial in itertools.product(range(3),repeat=2):
 for seq in itertools.product(list(itertools.product(range(2),range(3))),repeat=4):
  a=req(seq);assert compact(a,initial)==event(a,initial);ex+=1
for z in range(300):
 n=32;t=0;seq=[]
 for i in range(n):
  t+=rng.randrange(1,6);seq.append(Request(t,rng.randrange(3),rng.randrange(10)))
 initial=[rng.randrange(20) for i in range(3)]
 assert compact(seq,initial)==event(seq,initial);ex+=1
with Path('traces.csv').open('w') as f:
 w=csv.DictWriter(f,records[0].keys(),lineterminator="\n");w.writeheader();w.writerows(records)
print('PASS: closed recurrence, independent edge event simulator, sequential oracle, 1R1W collision exclusion.',ex,'additional exhaustive/random traces.')
print(Path('traces.csv').read_text(),end='')
