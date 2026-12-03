from pathlib import Path
import re,json,collections,hashlib,os
q=Path('.');d=json.loads((q/'functional.routed.json').read_text())['modules']['top']['cells']
db=Path(os.environ['ECP5_BITS_DB']).read_text();defaults=dict(re.findall(r'^\.config_enum (\S+) (\S+)\s*$',db,re.M))
def parse(file):
 out={};name=''
 for s in (q/file).read_text().splitlines():
  if s.startswith('.tile '):name=s[6:];out[name]={}
  elif s.startswith('enum: '):
   _,k,v=s.split();out[name][k]=v
 return out
tc=parse('functional.config');dc=parse('decoded.config')
def get(table,tile,k):return table[tile].get(k,defaults.get(k))
for i in range(65):
 c=d[f'core.b[0].unit.ret[{i}].stateq' if i<64 else 'core.b[0].unit.answerq'];P=c['parameters'];x,y,sl,k=re.fullmatch(r'X(\d+)/Y(\d+)/(SLICE[A-D]).FF([01])',c['attributes']['NEXTPNR_BEL']).groups()
 tile=f'R{y}C{x}:PLC2';r=f'{sl}.REG{k}'
 for tab in [tc,dc]:
  for p,val in [(r+'.LSRMODE','PRLD'),(r+'.SD','1'),(r+'.REGSET','RESET'),(sl+'.CEMUX','1'),(sl+'.GSR','DISABLED'),(sl+'.MODE','CCU2')]:
   assert get(tab,tile,p)==val,(tile,p,get(tab,tile,p),val)
for tab in (tc,dc):assert sum(v=='PRLD' and k.endswith('.LSRMODE') for t in tab.values() for k,v in t.items())==65
print('65/65 state + answer BELs: PRLD, SD1, REGSET RESET, CEMUX=1, GSR=DISABLED, CCU2 verified in ordinary output text config then in unpacked bitstream (using DB defaults).')
for f in ['functional.config','functional.bit','decoded.config']:
 print(f,hashlib.sha256((q/f).read_bytes()).hexdigest())
