"""Check the placed single-lane datapath and physical RAM boundary, not just a source formula."""
from pathlib import Path
from collections import Counter
from os import environ
import sys,json,hashlib

src=Path(sys.argv[1]);out=Path(sys.argv[2]);ref=Path(sys.argv[3])
mutation=sys.argv[4] if len(sys.argv)>4 else ''
def mod(f): return json.loads(f.read_text())['modules']['top']
doc=mod(src);cells=doc['cells'];refcells=mod(ref)['cells']
pre='core.b[0].unit.'
ns={n:s['bits'][0] for n,s in doc['netnames'].items() if len(s['bits'])==1}
drv={b:(n,p) for n,c in cells.items() for p,a in c['connections'].items() if c['port_directions'][p]=='output' for b in a}
ws=lambda b: f'n{b}'
def bit(o,p):
 b=o['connections'][p];assert len(b)==1,(p,b)
 return b[0]
def off(c,p):
 a=c['connections'].get(p,[])
 return not a or (len(a)==1 and (a[0]=='0' or cells[drv[a[0]][0]]['type']=='GND'))
inputs={n:b for n,b in [(ns['clk'],'clk'),(ns['reset'],'reset')]}
def alias(net,x,stage=True):
 b=ns[net]
 assert b not in inputs,(net,x,inputs.get(b))
 if stage:
  n,p=drv[b];r=cells[n];assert p=='Q' and r['type']=='TRELLIS_FF' and bit(r,'CLK')==ns['clk'],(net,n,p)
 inputs[b]=x
 return b
regs=[];data_names=[pre+f'arithmetic.bb[{i}]' for i in range(64)]
for i in range(64):
 n=pre+f'store.mem.0.{i//2}'; ram=cells[n]
 q=alias(data_names[i],f'prior[{i}]')
 a=alias(pre+f'arithmetic.hh[{i}]',f'amount[{i}]')
 b=alias(pre+f'older[{i}]',f'older[{i}]')
 r=alias(pre+f'store.q[{i}]',f'raw[{i}]',False)
 assert drv[r]==(n,f'DOB{i%2}') and bit(ram,f'DIA{i%2}')==q
 regs.append((drv[q][0],f'observed[{i}]'))
oldok=alias('result','oldok')
regs.append((drv[oldok][0],'answer'))
assert len({n for n,z in regs})==65
for n,z in [(pre+'hasold','have'),(pre+'eq1q','eq'),('core.v1','valid'),('pv','req'),(pre+'qualnz','wnz')]:
 alias(n,z)
mem={n:c for n,c in cells.items() if c['type']=='DP16KD'}
assert set(mem)==set(n for n,c in refcells.items() if c['type']=='DP16KD')=={pre+f'store.mem.0.{i}' for i in range(32)}
rows=list(mem.values())
for n,r in mem.items():
 p=r['parameters']
 assert p==refcells[n]['parameters'],n
 assert p['REGMODE_A']=='NOREG' and p['REGMODE_B']=='OUTREG'
 assert p['WRITEMODE_A']==p['WRITEMODE_B']=='NORMAL' and p['GSR']=='DISABLED'
 assert int(p['DATA_WIDTH_A'],2)==int(p['DATA_WIDTH_B'],2)==2
 assert bit(r,'CLKA')==bit(r,'CLKB')==ns['clk']
 # Check which neutral clock/read/write/CE inputs are unconnected as in
 # the exact reference, in addition to comparing all encoded mux settings.
 for pp in ('WEB','RSTA','RSTB','CEB','WEA','CEA','OCEA','OCEB','ADA0','ADB0'):
  a=r['connections'].get(pp,[]);b=refcells[n]['connections'].get(pp,[])
  if pp not in ('CEB','WEA'): assert len(a)==len(b)==0,(n,pp,a,b)
for i in range(13):
 for pp,port in [('ADB','key'),('ADA','prevkey')]:
  bs={bit(r,pp+str(i+1)) for r in rows}
  assert len(bs)==1
  b=bs.pop();n,p=drv[b]
  assert b not in inputs and p=='Q' and cells[n]['type']=='TRELLIS_FF' and bit(cells[n],'CLK')==ns['clk']
  inputs[b]=f'{port}[{i}]'
assert len({bit(r,'CEB') for r in rows})==len({bit(r,'WEA') for r in rows})==1
assert not any('MULT' in r['type'] or 'ALU54' in r['type'] for r in cells.values())
have=inputs.copy(); logic=[];seen=set();counts=Counter()
def pin(c,p):
 a=c['connections'].get(p,[])
 if a:return get(a[0])
 # Pin rules are taken from the pinned ECP5 generator: unused LUT inputs
 # are tied high. We do not allow an omitted carry/control/data pin here.
 if c['type']=='TRELLIS_COMB' and p in 'ABCD':return "1'b1"
 raise ValueError((p,c))
def get(b):
 if b in ('0','1'):return "1'b"+b
 if b in have:return have[b]
 n,p=drv[b];c=cells[n];t=c['type'];P=c['parameters']
 if t in ('VCC','GND'):return "1'b1" if t=='VCC' else "1'b0"
 assert t=='TRELLIS_COMB' and p in ('F','FCO'),(n,p,t)
 if n in seen:return ws(b)
 seen.add(n);u='u'+str(len(seen))
 def output(p):
  a=c['connections'].get(p,[])
  if not a:return ''
  s=ws(a[0]);logic.append('wire '+s+';');have[a[0]]=s;return s
 f=output('F');ps=[pin(c,k) for k in 'ABCD'];iv=P['INITVAL']
 if P.get('MODE')=='CCU2':
  counts['native-carry-half']+=1
  co=output('FCO');ci=pin(c,'FCI') if c['connections'].get('FCI') else "1'b0"
  inj=P['CCU2_INJECT1']
  logic.append(f"""CCU2C #(.INIT0(16'b{iv}),.INIT1(16'hffff),.INJECT1_0("{inj}"),.INJECT1_1("NO")) {u}(.A0({ps[0]}),.B0({ps[1]}),.C0({ps[2]}),.D0({ps[3]}),.CIN({ci}),.S0({f}),.COUT({co}),.A1(1'b0),.B1(1'b0),.C1(1'b0),.D1(1'b0));""")
 else:
  counts['logic LUT4']+=1
  logic.append(f"LUT4 #(.INIT(16'b{iv})) {u}(.A({ps[0]}),.B({ps[1]}),.C({ps[2]}),.D({ps[3]}),.Z({f}));")
 return ws(b)
reglines=[]
for i,(n,target) in enumerate(regs):
 c=cells[n];p=c['parameters']
 assert p['SD'].strip()=='1' and p['GSR']=='DISABLED' and p['CEMUX'].strip()=='1' and p['CLKMUX']=='CLK'
 assert p.get('LSRMODE','LSR')=='LSR' and off(c,'LSR')
 assert bit(c,'CLK')==ns['clk']
 d=pin(c,'DI')
 if mutation=='sum' and i==7:d='~'+d
 if mutation=='accepted' and i==64:d='~'+d
 counts['direct DI']+=1
 reglines.append(f'always @(posedge clk) {target}<={d};')
ce=get(bit(rows[0],'CEB'));we=get(bit(rows[0],'WEA'))
if mutation=='ce':ce='~'+ce
out.write_text('''module packed_miter(input wire clk,reset,req,wnz,valid,eq,oldok,have,
 input wire [12:0] key,prevkey, input wire [63:0] prior,older,amount,raw,output wire match);
reg [63:0] observed,expected_state;
reg answer,expected_answer;
'''+ '\n'.join(logic+reglines)+ '''
wire [63:0] selected=(eq&&oldok)?prior:(have?older:raw);
wire [64:0] sum={1'b0,selected}+{1'b0,amount};
always @(posedge clk) begin
 expected_state<=sum[63:0];
 expected_answer<=valid&&!reset&&!sum[64];
end
wire actual_read='''+ce+''', actual_write='''+we+''';
assign match=expected_state==observed && expected_answer==answer
 && actual_read==(req&&!reset&&!(oldok&&key==prevkey))
 && actual_write==(!reset&&oldok&&wnz)
 && !(actual_read&&actual_write&&key==prevkey);
endmodule
''')
print('placed cone:',dict(counts),'32 equal DP16KD modes + INIT payloads; route SHA',hashlib.sha256(src.read_bytes()).hexdigest())
