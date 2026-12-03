import json, os, collections
from nextpnrpy_ecp5 import STRENGTH_USER
design=json.load(open('placement.json'))
layout="compact_rams"
names={n for n,c in ctx.cells}
points=[]
for bel in ctx.getBels():
    if 'EBR' not in str(bel).split('/')[-1]: continue
    p=ctx.getBelLocation(bel)
    if p.x >= 33: points.append((p.x,p.y,bel))
rows=collections.Counter(y for x,y,b in points)
assert len(points)>=32 and len(rows)>=2
ys=sorted(rows)
options=[]
for ya,yb in zip(ys,ys[1:]):
    for cx in range(44,55):
        row1=sorted((a for a in points if a[1]==ya),key=lambda a:(abs(a[0]-cx),a[0]))[:16]
        row2=sorted((a for a in points if a[1]==yb),key=lambda a:(abs(a[0]-cx),a[0]))[:16]
        if len(row1)!=16 or len(row2)!=16: continue
        s=row1+row2
        mx=sum(x for x,y,b in s)//32
        my=(ya+yb)//2
        score=(max(abs(x-mx)+abs(y-my) for x,y,b in s),sum(abs(x-mx)+abs(y-my) for x,y,b in s),abs(mx-49))
        options.append((score,mx,my,s))
assert options
score,mx,my,selected=min(options,key=lambda a:a[0])
print('physical hub',mx,my,'score',score,'legal EBR rows',dict(rows))
if layout=='compact_rams':
    for cell,(_,_,bel) in zip(design['ebr'],sorted(selected,key=lambda a:(a[0],a[1]))):
        assert cell in names
        ctx.bindBel(bel,ctx.cells[cell],STRENGTH_USER)
elif layout=='compact_region':
    ctx.createRectangularRegion('store',min(x for x,y,b in selected),min(y for x,y,b in selected),max(x for x,y,b in selected),max(y for x,y,b in selected))
    for cell in design['ebr']: ctx.constrainCellToRegion(cell,'store')
else: raise ValueError(layout)
ctx.createRectangularRegion('gate',max(1,mx-5),my-4,mx+5,my+4)
ctx.createRectangularRegion('source',max(1,mx-8),my-6,mx+8,my+6)

fixed={
 'core.tx_key_TRELLIS_FF_Q_11':'SLICED.FF0',
 'pv_LUT4_A_D_LUT4_Z_D_PFUMX_Z_C0_LUT4_Z':'SLICED.K0',
 'pv_LUT4_A_D_LUT4_Z_D_PFUMX_Z_BLUT_LUT4_Z':'SLICEC.K0',
 'pv_LUT4_A_D_LUT4_Z_D_PFUMX_Z_ALUT_LUT4_Z':'SLICEC.K1',
 'pv_LUT4_A_D_LUT4_Z':'SLICEA.K0',
 'pv_LUT4_A':'SLICEB.K0',
}
legal=set(ctx.getBels())
for cell,slot in fixed.items():
    bel=f'X{mx}/Y{my}/{slot}'
    assert cell in names and bel in legal,(cell,bel)
    ctx.bindBel(bel,ctx.cells[cell],STRENGTH_USER)

for cell in design['ce']:
    assert cell in names,cell
    ctx.constrainCellToRegion(cell,'gate')
for cell in design['ff']:
    assert cell in names,cell
    ctx.constrainCellToRegion(cell,'source')
