import json,os
from nextpnrpy_ecp5 import STRENGTH_USER
m=json.load(open(os.environ['CA_PLACEMENT']))
des=json.load(open('placement.json'))
legal=set(map(str,ctx.getBels()));here=set(n for n,c in ctx.cells)
for n,b in m['fixed'].items():
 assert n in here and b in legal,(n,b)
 ctx.bindBel(b,ctx.cells[n],STRENGTH_USER)
if m['region']:
 # Match reference control locality: RAM enable coaligned near middle.
 ctx.createRectangularRegion('gate',44,27,54,35)
 ctx.createRectangularRegion('source',41,25,57,37)
 for n in des['ce']: ctx.constrainCellToRegion(n,'gate')
 for n in des['ff']: ctx.constrainCellToRegion(n,'source')
