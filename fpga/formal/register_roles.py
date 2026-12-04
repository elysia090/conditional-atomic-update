from pathlib import Path
import json

def load(path):
    mods=json.loads(Path(path).read_text())['modules']
    return mods['ca_stripe_ingress'] if 'ca_stripe_ingress' in mods else mods['top']

def outputs(cells):
    return {b:(n,p) for n,c in cells.items() for p,a in c['connections'].items()
            if c['port_directions'][p]=='output' for b in a if isinstance(b,int)}

def pin(c,p):
    [b]=c['connections'][p]
    return b

def rambits(net,port):
    return [pin(net['cells'][f'ram_{i}'],port+str(j)) for i in range(32) for j in (0,1)]

def mapped_roles(net):
    cells=net['cells']
    drivers=outputs(cells)
    ffs={n:c for n,c in cells.items() if c['type']=='TRELLIS_FF'}
    direct={pin(c,'DI'):pin(c,'Q') for c in ffs.values()}
    ports=net['ports']
    names=net['netnames']
    named=lambda n:names[n]['bits']
    keys=['pv','v0','v1','k0','k1','x0','nz0','nz1','qualnz','eq1','eq1q','eq2',
          'col0','hasold','saved0','older']
    alias={n:named(n) for n in keys}
    alias.update(
        pk=[pin(cells['ram_0'],'ADB'+str(j)) for j in range(1,14)],
        k2=[pin(cells['ram_0'],'ADA'+str(j)) for j in range(1,14)],
        pa=[direct[b] for b in ports['slot_amount']['bits']],
        x1=[direct[b] for b in alias['x0']],
        answer=ports['result']['bits'],result_valid=ports['result_valid']['bits'],
        latest=rambits(net,'DIA'),
    )
    roles={name:[drivers[b][0] for b in bits] for name,bits in alias.items()}
    seen=[n for role in roles.values() for n in role]
    assert len(seen)==449 and len(set(seen))==449 and set(seen)==ffs.keys()
    assert all([pin(cells[n],'Q')for n in role]==alias[k] for k,role in roles.items())
    return roles

def bind_roles(net,roles):
    cells=net['cells']
    return {k:[pin(cells[n],'Q')for n in ns] for k,ns in roles.items()} | {'raw':rambits(net,'DOB')}
