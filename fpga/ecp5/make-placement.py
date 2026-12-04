import json
import sys

source = json.load(open(sys.argv[1]))
cells = source['modules']['top']['cells']
drivers = {b: n for n, x in cells.items() for p, d in x['port_directions'].items()
           if d == 'output' for b in x['connections'][p] if isinstance(b, int)}
ebrs = sorted((n for n, x in cells.items() if x['type'] == 'DP16KD'),
              key=lambda n: int(n.rsplit('.', 1)[1]))
enables = {b for n in ebrs for b in cells[n]['connections']['CEB']}
if len(enables) != 1 or len(ebrs) != 32:
    raise ValueError('unexpected RAM read enable or EBR count')
todo, comb, ff = list(enables), set(), set()
while todo:
    b = todo.pop()
    n = drivers.get(b)
    if n is None or n in comb or n in ff:
        continue
    x = cells[n]
    if x['type'] != 'TRELLIS_COMB':
        if x['type'] == 'TRELLIS_FF':
            ff.add(n)
        continue
    comb.add(n)
    todo.extend(v for p, d in x['port_directions'].items() if d == 'input'
                for v in x['connections'][p] if isinstance(v, int))
with open(sys.argv[2], 'w') as f:
    json.dump({'ebr': ebrs, 'ce': sorted(comb), 'ff': sorted(ff)}, f)

