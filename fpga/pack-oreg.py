# Validate and pack the fixed W64/K8192 output-register mapping.
from collections import defaultdict, Counter
import json,sys
d=json.load(open(sys.argv[1]));[m]=[x for x in d["modules"].values() if int(x.get("attributes",{}).get("top","0"),2)]; cells=m["cells"]; net=m["netnames"]
sink=defaultdict(list)
for n,c in cells.items():
 for p,k in c["port_directions"].items():
  if k=="input":
   for v in c["connections"].get(p,[]):
    if isinstance(v,int):sink[v].append((n,p))
top_outputs={b for port in m["ports"].values() if port["direction"] in ("output","inout") for b in port["bits"]}
sampled=net["core.state_bank.sampled"]["bits"]; rd=net["core.raw"]["bits"]
assert len(sampled)==len(rd)==64 and len(set(sampled))==64
want=dict(zip(sampled,rd))
assert all("init" not in net[n].get("attributes",{}) for n in ("core.raw","core.state_bank.sampled"))
kept=set(); remove=set(); packed=0
for n,c in list(cells.items()):
 if c["type"]!="DP16KD":continue
 p=c["connections"];attr=c["parameters"]
 assert int(attr["DATA_WIDTH_A"],2)==int(attr["DATA_WIDTH_B"],2)==2 and attr["GSR"]=="DISABLED"
 assert attr["REGMODE_B"]=="NOREG" and p["OCEB"]==["1"] and p["RSTB"]==["0"] and p["WEB"]==["0"]
 changed=0
 for name,bb in list(p.items()):
  if not name.startswith("DOB") or len(bb)!=1 or bb[0] not in want:continue
  b=bb[0]; assert b not in kept
  [(f,port)]=sink[b]; assert port=="DI" and f not in remove
  ff=cells[f]; q=ff["connections"]; a=ff["parameters"]
  assert ff["type"]=="TRELLIS_FF" and q["CLK"]==p["CLKB"] and q["LSR"]==["0"]
  assert q["DI"]==[b] and q["Q"]==[want[b]]
  assert a["CEMUX"].strip()=="1" and a["CLKMUX"]=="CLK" and a["GSR"]=="DISABLED"
  p[name]=q["Q"]; kept.add(b); remove.add(f); changed+=1
 assert changed==2
 # x2 uses NORMAL, not the mapper's default READBEFOREWRITE.
 # A is used only for writing, B only for reading, and the RTL forbids overlaps.
 assert p["CLKA"]==p["CLKB"] and attr["REGMODE_A"]=="NOREG"
 assert attr["WRITEMODE_A"]==attr["WRITEMODE_B"]=="READBEFOREWRITE"
 assert all(b not in sink and b not in top_outputs
            for pin,bits in p.items() if pin.startswith("DOA")
            for b in bits if isinstance(b,int))
 attr["WRITEMODE_A"]=attr["WRITEMODE_B"]="NORMAL"
 attr["REGMODE_B"]="OUTREG";packed+=1
assert packed==int(sys.argv[3]) and kept==set(want) and len(remove)==64
for f in remove:del cells[f]
json.dump(d,open(sys.argv[2],"w"))
print("REGISTERED",packed,"EBR",len(remove),"FF migrated",dict(Counter(x["type"] for x in cells.values())))
