import json
import re
from nextpnrpy_ecp5 import STRENGTH_USER

fixed=json.load(open('map.json'))
regions=json.load(open('placement.json'))
for cell,bel in fixed.items():
    assert ctx.checkBelAvail(bel),(cell,bel)
    ctx.bindBel(bel,ctx.cells[cell],STRENGTH_USER)

# The physical center is defined by the two assigned EBR strips. Use the same
# small region for the compare/CE controls and a wider one for their sources.
xy=[tuple(map(int,re.match(r'X(\d+)/Y(\d+)/',fixed[c]).groups())) for c in regions['ebr']]
mx=sum(x for x,_ in xy)//len(xy)
my=(min(y for _,y in xy)+max(y for _,y in xy))//2
for tag,dx,dy,cells in [('gate',5,4,regions['ce']),('source',8,6,regions['ff'])]:
    ctx.createRectangularRegion(tag,max(1,mx-dx),my-dy,mx+dx,my+dy)
    for name in cells:
        ctx.constrainCellToRegion(name,tag)
