"""Proof-only extraction of the generated ECP5 register and memory-pin transition."""
from pathlib import Path
import collections
import sys
import json
from register_roles import outputs,load,pin,mapped_roles,bind_roles

m=load(sys.argv[1])
models=Path(sys.argv[2])
routed='--routed' in sys.argv[3:]
# Derive the register binding from the mapped netlist once per arm, and
# rebind every placed proof to the actual Q and mode of those native cells.
role_file=Path('registers.json')
if not routed:role_file.write_text(json.dumps(mapped_roles(m),sort_keys=True)+'\n')
registration=json.loads(role_file.read_text())
mutation=next((x[9:] for x in sys.argv[3:] if x.startswith('--mutate=')),None)
assert mutation in (None,'mode','pin','ce')
nfloat=0

fields=[(n,int(w)) for n,w in (row.split() for row in Path('roles.tsv').read_text().splitlines())]
assert len(fields)==23 and sum(w for _,w in fields)==449
state=[f'{n}:{i}' for n,w in fields for i in reversed(range(w))]
def field(signal,key):
    return f'{signal}[{len(state)-1-state.index(key)}]'
ram_dynamic=['WEA','CEB','DIA0','DIA1']+[f'AD{d}{i}' for d in 'AB' for i in range(1,14)]
rams={i:m['cells'][f'ram_{i}'] for i in range(32)}
for i,c in rams.items():
    p=c['parameters']
    assert c['type']=='DP16KD'
    assert c['connections']['CLKA']==c['connections']['CLKB']==m['ports']['clk']['bits']
    assert (p['REGMODE_A'],p['REGMODE_B'])==('NOREG','OUTREG')
    for side in 'AB':
        assert int(p['DATA_WIDTH_'+side],2)==2 and p['WRITEMODE_'+side]=='NORMAL'
        assert p['CLK'+side+'MUX']=='CLK'+side
        assert p['CSDECODE_'+side]=='0b000'
    assert (p['RESETMODE'],p['ASYNC_RESET_RELEASE'],p['GSR'])==('ASYNC','ASYNC','DISABLED')
    modes={'CEA':'CEA','OCEA':'OCEA','OCEB':'OCEB','ADA0':'0','ADB0':'0',
           **{n:'INV' for n in ['CSA0','CSA1','CSA2','CSB0','CSB1','CSB2','RSTA','RSTB','WEB']}}
    for port,expected in modes.items():
        if routed:
            assert not c['connections'].get(port) and p[port+'MUX'].strip()==expected,(i,port)
        else:
            assert pin(c,port)==('1' if expected==port else '0'),(i,port)
    assert all(p.get(n+'MUX',n)==n for n in ram_dynamic)
    for n in range(64):
        bits=p[f'INITVAL_{n:02X}']
        assert len(bits)==320 and set(bits)<=set('01')

def gen(m):
    tag="native"
    global nfloat
    cs=m['cells']; drv=outputs(cs); rr=bind_roles(m,registration)
    fs={k for k,c in cs.items()if c['type']=='TRELLIS_FF'}
    rr2={f'{n}:{i}' :v for n,vs in rr.items() if n!='raw' for i,v in enumerate(vs)}
    assert set(state)==set(rr2) and len(state)==449,(len(state),len(rr2))
    ds={k:drv[v] for k,v in rr2.items()}; assert {n for n,p in ds.values() if p=='Q'}==fs and len(ds)==len(fs)
    names={rr2[k]:field("q", k) for k in state}
    names.update({b:f"raw[{i}]"for i,b in enumerate(rr['raw'])})
    for p,w in [('slot_valid',1),('slot_key',13),('slot_amount',64),('reset',1)]:
        q=m['ports'][p]['bits'];assert len(q)==w
        names.update({b:(f'{p}[{i}]'if w>1 else p)for i,b in enumerate(q)})
    names.update({'0':"1'b0",'1':"1'b1"})
    seen=set(); decl=[]; lines=[]; cnt=collections.Counter()
    def expr(b):
        global nfloat
        if b in names:return names[b]
        assert isinstance(b,int),b
        n,p=drv[b]; c=cs[n]; typ=c['type']; pars=c['parameters']
        if typ in ('VCC','GND'):return "1'b1"if typ=='VCC'else"1'b0"
        assert n not in seen and typ in ('CCU2C','LUT4','PFUMX','L6MUX21','TRELLIS_COMB'),(n,typ,p)
        seen.add(n); cnt[typ]+=1
        u=f"{tag}_u_{len(seen)}"
        for z,d in c['port_directions'].items():
            if d=='output' and c['connections'][z]:
                qi=pin(c,z); qi_name=f'{tag}_n_{qi}'
                names[qi]=qi_name; decl.append(f'wire {qi_name};')
        if typ=='TRELLIS_COMB':
            mode=pars.get('MODE','LOGIC')
            assert mode in ('LOGIC','CCU2'),n
            bel=c['attributes']['NEXTPNR_BEL']
            upper=bel.endswith('.K1')
            assert upper or not c['connections'].get('FXA'),n
            def inport(k):
                a=c['connections'].get(k,[])
                if a:return expr(a[0])
                if k in 'ABCD':return "1'b1" # pinned ECP5 bitstream LUT input tie
                if k=='FCI' and mode=='CCU2':
                    global nfloat
                    g=f'floating[{nfloat}]';nfloat+=1;return g
                return "1'b0"
            def outport(k):
                a=c['connections'].get(k,[])
                return names[a[0]] if a else ''
            init=pars['INITVAL']
            if mode=='CCU2':
                # The pinned TRELLIS_COMB model shadows its output FCO in
                # CCU2 mode. Use the official first CCU2C half instead.
                g=','.join(f'.{k}0({inport(k)})'for k in 'ABCD')
                inj=pars['CCU2_INJECT1']; f=outport('F'); co=outport('FCO'); ci=inport('FCI')
                lines.append(f"""CCU2C #(.INIT0(16'b{init}),.INIT1(16'hffff),.INJECT1_0("{inj}"),.INJECT1_1("NO")) {u}({g},.CIN({ci}),.S0({f}),.COUT({co}),.A1(1'b0),.B1(1'b0),.C1(1'b0),.D1(1'b0));""")
            else:
                pins=','.join(f'.{k}({inport(k)})' for k in ('A','B','C','D','M','F1','FXA','FXB'))
                observed=','.join(f'.{k}({outport(k)})' for k in ('F','OFX'))
                lines.append(f"TRELLIS_COMB #(.INITVAL(16'b{init}),.IS_Z1(1'b{int(upper)})) {u}({pins},{observed});")
        else:
            pin_expr=['.'+k+'('+ (expr(a[0])if a else '')+')'for k,a in c['connections'].items()]
            atoms=[]
            for k,v in pars.items():
                value=('"'+v+'"' if k.startswith('INJECT')else f"{len(v)}'b{v}")
                atoms.append(f'.{k}({value})')
            init=' #('+','.join(atoms)+')' if atoms else ''
            lines.append(typ+init+' '+u+'('+','.join(pin_expr)+');')
        return names[b]
    comparisons=[]
    for key in state:
        n,_=ds[key]; c=cs[n]; p=c['parameters']; clk=m['ports']['clk']['bits']
        assert c['connections']['CLK']==clk and p['GSR']=='DISABLED' and p['CEMUX'].strip()=='1'
        assert p.get('CLKMUX','CLK')=='CLK' and p.get('LSRMUX','LSR')=='LSR'
        assert p.get('SRMODE','LSR_OVER_CE')=='LSR_OVER_CE' and p['REGSET']=='RESET'
        data_pin='M' if routed and p['SD'].strip()=='0' else 'DI'
        d=expr(pin(c,data_pin)); rst=expr(pin(c,'LSR'))if c['connections'].get('LSR')else "1'b0"
        mode=p.get('LSRMODE','LSR')
        if mutation=='mode' and key=='latest:7':mode='LSR'
        assert mode in ('LSR','PRLD')
        if mode=='PRLD':
            assert data_pin=='DI'
            preload=expr(pin(c,'M'))
            if mutation=='pin' and key=='latest:9':preload='~'+preload
            observed=f'({rst} ? {preload} : {d})'
        else:
            observed=f'(!{rst} && {d})'
        comparisons.append(f'({field("expected",key)} == {observed})')
    for i,c in rams.items():
        desired=['wr','rd',f'wdata[{2*i}]',f'wdata[{2*i+1}]']
        desired += [f'{d.lower()}k[{j}]' for d in ('W','R') for j in range(13)]
        for want,k in zip(desired,ram_dynamic):
            actual=expr(pin(c,k))
            if mutation=='ce' and i==0 and k=='CEB':actual='~'+actual
            comparisons.append(f'({want} == {actual})')
    for p in ('result','result_valid'):
        comparisons.append(f'(spec_{p} == {expr(m["ports"][p]["bits"][0])})')
    assert len(comparisons)==1411
    print('Compare 449 next-state bits, 960 physical RAM pins and both outputs; primitive cones:',dict(cnt))
    return '\n'.join(decl+lines+[
        'wire [1410:0] agrees = {\n'+',\n'.join(comparisons)+'};',
        'assign match = &agrees;',
    ])

header="""module native_miter(input [448:0] q, input [63:0] raw,slot_amount,
input [12:0] slot_key, input slot_valid,reset, input [63:0] floating, output match);
wire [448:0] expected;
wire rd,wr;
wire [12:0] rk,wk;
wire [63:0] wdata;
wire spec_result_valid,spec_result;
ca_transition spec(.q(q),.raw(raw),.slot_amount(slot_amount),.slot_key(slot_key),
    .slot_valid(slot_valid),.reset(reset),.d(expected),.rd(rd),.wr(wr),
    .rk(rk),.wk(wk),.wdata(wdata),.result_valid(spec_result_valid),.result(spec_result));
"""
Path('miter.v').write_text(header+gen(m)+'\nendmodule\n')
def module(f,n):
    s=(models/f).read_text(); start=s.index('module '+n+'(')if 'module '+n+'(' in s else s.index('module '+n+' (')
    return s[start:s.index('endmodule',start)+9]
Path('logic.v').write_text('\n'.join([module('common_sim.vh',n)for n in ('LUT4','LUT2','PFUMX','L6MUX21','TRELLIS_COMB')]+[module('ccu2c_sim.vh','CCU2C')])+'\n')
assert nfloat<=64
print('Unbound carry inputs quantified:',nfloat)
