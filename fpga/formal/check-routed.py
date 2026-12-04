from pathlib import Path
import json,sys,collections,hashlib,re,os
src=Path(sys.argv[1]); out=Path(sys.argv[2]);mut=sys.argv[3] if len(sys.argv)>3 else 'none'
doc=json.loads(src.read_text())['modules']['top'];cells=doc['cells']; pre='core.b[0].unit.'
drv={b:(n,p) for n,c in cells.items() for p,a in c['connections'].items() if c['port_directions'][p]=='output' for b in a};ns={n:s['bits'][0] for n,s in doc['netnames'].items() if len(s['bits'])==1}
v=lambda n:ns[n]; ws=lambda b:f'n{b}'; bit=lambda c,k:c['connections'][k][0]
inputs={};ports=['input wire clk','input wire [63:0] raw, older, prior, amount','input wire have,eq,oldok,reset,valid','input wire [1023:0] floating','output wire match']; nfloat=0
for i in range(64):
 reg=cells[pre+f'ret[{i}].stateq']; bram=cells[pre+f'store.mem.0.{i//2}']
 assert reg['type']=='TRELLIS_FF' and reg['parameters']['LSRMODE']=='PRLD';p=reg['parameters']; assert (p['SD'].strip(),p['GSR'],p['SRMODE'])==('1','DISABLED','LSR_OVER_CE')
 bb=ns[pre+f'cold.b[{i}]']; x=ns[pre+f'prev.h[{i}]']; r=ns[pre+f'store.q[{i}]']; q=bit(reg,'Q')
 assert bit(bram,f'DOB{i%2}')==r and bit(bram,f'DIA{i%2}')==q
 assert drv[bb][1]=='Q' and drv[x][1]=='Q' and drv[r][1]==f'DOB{i%2}'
 inputs.update({q:f'prior[{i}]',bb:f'older[{i}]',r:f'raw[{i}]',x:f'amount[{i}]'})
for n,z in [(pre+'hasold','have'),(pre+'eq1q','eq'),('result','oldok'),('reset','reset'),('core.v1','valid')]:inputs[v(n)]=z
ports.extend(['input wire [12:0] key,prevkey','input wire req,wnz'])
rows=[cells[pre+f'store.mem.0.{i}'] for i in range(32)]
# The read/write key cut is identified from the ACTUAL physical 32 EBR address ports.
for i in range(13):
 for pp,port in [('ADB','key'),('ADA','prevkey')]:
  bits={bit(r,pp+str(i+1)) for r in rows};assert len(bits)==1
  b=bits.pop();assert drv[b][1]=='Q';inputs[b]=f'{port}[{i}]'
assert len({bit(r,'CEB') for r in rows})==1 and len({bit(r,'WEA') for r in rows})==1
inputs[ns['pv']]='req';inputs[ns[pre+'qualnz']]='wnz'
have=inputs.copy(); seen=set(); logic=[]; counts=collections.Counter()
def pin(c,p):
 global nfloat
 a=c['connections'].get(p,[])
 if a:return get(a[0])
 # nextpnr/ecp5/bitstream.cc::write_comb explicitly ties each unused LUT input pin high.
 if c['type']=='TRELLIS_COMB' and p in ('A','B','C','D'):return "1'b1"
 s=f'floating[{nfloat}]';nfloat+=1;return s
def get(b):
 if b in have:return have[b]
 n,p=drv[b];c=cells[n];t=c['type'];P=c['parameters']
 if t in ('VCC','GND'):return "1'b1" if t=='VCC' else "1'b0"
 assert t=='TRELLIS_COMB',(n,p)
 if n in seen:return ws(b)
 seen.add(n);assert p in ('F','FCO'),(p,n)
 u='u'+str(len(seen))
 def output(p):
  a=c['connections'].get(p,[])
  if not a:return ''
  s=ws(a[0]);logic.append('wire '+s+';');have[a[0]]=s;return s
 F=output('F');g=[pin(c,k) for k in 'ABCD']; iv=P['INITVAL']
 if P.get('MODE')=='CCU2':
  counts['native-carry-half']+=1
  co=output('FCO');ci=pin(c,'FCI'); inject=P['CCU2_INJECT1']
  # Run this half through bit 0 of the public 2-bit model, with bit 1 passing its carry.
  logic.append(f'''CCU2C #(.INIT0(16'b{iv}),.INIT1(16'hffff),.INJECT1_0("{inject}"),.INJECT1_1("NO")) {u}(.A0({g[0]}),.B0({g[1]}),.C0({g[2]}),.D0({g[3]}),.CIN({ci}),.S0({F}),.COUT({co}),.A1(1'b0),.B1(1'b0),.C1(1'b0),.D1(1'b0));''')
 else:
  counts['logic LUT4']+=1;logic.append(f"LUT4 #(.INIT(16'b{iv})) {u}(.A({g[0]}),.B({g[1]}),.C({g[2]}),.D({g[3]}),.Z({F}));")
 return ws(b)
reglines=[]
for i in range(65):
 n=pre+(f'ret[{i}].stateq' if i<64 else 'answerq');c=cells[n];P=c['parameters'];sd=P['SD'].strip();d=pin(c,'DI' if sd=='1' else 'M');m=pin(c,'M');s=pin(c,'LSR')
 assert bit(c,'CLK')==v('clk') and P['CEMUX'].strip()=='1'
 mode=P.get('LSRMODE','LSR');regset=P.get('REGSET','RESET');sr=P.get('SRMODE','LSR_OVER_CE');gsr=P.get('GSR','ENABLED')
 if i==7 and mut=='mode':mode='LSR'
 if i==9 and mut=='pin':m='~'+m
 counts['PRLD/SD='+mode+'/'+sd]+=1
 reglines.append(f'''TRELLIS_FF #(.REGSET("{regset}"),.LSRMODE("{mode}"),.CEMUX("1"),.SRMODE("{sr}"),.GSR("{gsr}")) r{i}(.CLK(clk),.DI({d}),.M({m}),.LSR({s}),.Q({'observed['+str(i)+']' if i<64 else 'answer'}),.CE(1'b1));''')
cebit=get(bit(rows[0],'CEB'));webit=get(bit(rows[0],'WEA'))
if mut=='ce':cebit='~'+cebit
# The reference always selects the logical prestate before doing one addition.
# The optional generated module is also exercised by the end-to-end W64 oracle.
hardcaml = os.environ.get('CA_HARDCAML_REF')
reference = Path(hardcaml).read_text() + '\n' if hardcaml else ''
sum_expr = (
 'forwarded_sum ref_sum (.raw(raw),.older(older),.prior(prior),.amount(amount),.have(have),.hot(hot),.sum(expected_sum));'
 if hardcaml else
 "assign expected_sum = {1'b0,(hot?prior:(have?older:raw))}+{1'b0,amount};"
)
s=reference+'module packed_miter('+','.join(ports)+');\nwire [63:0] observed;wire answer;\n'+'\n'.join(logic+reglines)+'''
wire hot=eq && oldok;
wire [64:0] expected_sum;
'''+sum_expr+'''
reg [63:0] expected_reg; reg expected_answer;
always @(posedge clk) begin
 expected_reg<=expected_sum[63:0];
 expected_answer<=!reset && valid && !expected_sum[64];
end
wire actual_read='''+cebit+''';wire actual_write='''+webit+''';
wire read_ok = (actual_read == (req && !reset && !(oldok && key==prevkey)));
wire write_ok = (actual_write == (!reset && oldok && wnz));
wire collision_free = !(actual_read && actual_write && (key==prevkey));
assign match=(expected_reg==observed) && (expected_answer==answer) && read_ok && write_ok && collision_free;
endmodule
'''
out.write_text(s);print(f'cone: {dict(counts)}; unconstrained cut input includes all data, tags, {nfloat} disconnected pin inputs; netlist {hashlib.sha256(src.read_bytes()).hexdigest()}')
def module(file,name):
 s=Path(os.environ['ECP5_MODELS'],file).read_text(); b=s.index('module '+name+'(');e=s.index('endmodule',b)+len('endmodule');return s[b:e]
models='\n'.join([module('common_sim.vh','LUT4'),module('common_sim.vh','LUT2'),module('ccu2c_sim.vh','CCU2C'),module('common_sim.vh','TRELLIS_FF')])
Path('public_models.v').write_text(models)
# No power-on value is needed in a one-step miter. Overapproximate undefined GSR-disabled preload flops rather than assuming an initial bit.
Path('formal_models.v').write_text(models.replace('initial Q = srval;', '/* All register initial values unconstrained in this one-step miter. */'))
