"""Resolve explicit floorplan roles and identify the physical read-control cone."""
import json
from pathlib import Path
import sys

def read(p):
    return json.loads(Path(p).read_text())

def write(p,d):
    Path(p).write_text(json.dumps(d,sort_keys=True,indent=1)+'\n')

def bits(c,p):
    return c['connections'].get(p,())

def role_chain(c,label):
    carry={n:r for n,r in c.items() if r['parameters'].get('MODE')=='CCU2'}
    prev={b:n for n,x in carry.items()for b in bits(x,'FCO')}
    succ={b:n for n,x in carry.items()for b in bits(x,'FCI')}
    n=label
    seq=[n]
    while bits(carry[n],'FCI') and bits(carry[n],'FCI')[0] in prev:
        n=prev[bits(carry[n],'FCI')[0]];seq.insert(0,n)
    n=seq[-1]
    while bits(carry[n],'FCO') and bits(carry[n],'FCO')[0] in succ:
        n=succ[bits(carry[n],'FCO')[0]];seq.append(n)
    assert len(set(seq))==len(seq)
    return seq

def regions(c):
    ram=[f'ram_{i}' for i in range(32)]
    assert set(ram)=={n for n,x in c.items()if x['type']=='DP16KD'}
    src={b:n for n,x in c.items()for p,d in x['port_directions'].items()
         if d=='output' for b in bits(x,p)}
    todo=list({b for n in ram for b in bits(c[n],'CEB')})
    assert len(todo)==1
    comb=set();ff=set()
    while todo:
        b=todo.pop()
        if b not in src:continue
        n=src[b];x=c[n]
        if x['type']=='TRELLIS_FF':ff.add(n)
        elif x['type']=='TRELLIS_COMB' and n not in comb:
            comb.add(n)
            todo.extend(a for p,d in x['port_directions'].items()if d=='input'
                        for a in bits(x,p)if isinstance(a,int))
    assert len(comb)==12 and len(ff)==28
    return dict(ebr=ram,ce=sorted(comb),ff=sorted(ff))

def production(c,plan):
    loc=plan['direct'].copy()
    for item in plan['carry_guards']:
        seq=role_chain(c,item['role']+'$CCU2_COMB0')
        assert len(seq)==item['length']
        guards=seq[:2]+seq[-2:]
        assert all(n not in loc for n in guards)
        loc.update(zip(guards,item['before']+item['after']))
    assert len(loc)==len(set(loc.values()))==251
    assert set(loc)<=set(c)
    return loc

if __name__=='__main__':
    c=read(sys.argv[1])['modules']['top']['cells'];plan=read(sys.argv[2])
    write('map.json',production(c,plan))
    write('placement.json',regions(c))
