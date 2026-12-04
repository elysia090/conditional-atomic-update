"""Freeze the training-selected geometry before reading any paired holdout result."""
from pathlib import Path
import hashlib,json,statistics
layouts={}
for layout in ('free','row26','row27'):
 data={str(seed):json.loads(Path(f'base-run/{layout}-{seed}.report.json').read_text())['fmax']['clk']['achieved'] for seed in (401,409,419)}
 p=Path(f'{layout}-anchor.json')
 layouts[layout]={'MHz':data,'median':statistics.median(data.values()),'min':min(data.values()),'anchors':len(json.loads(p.read_text())['fixed']),'map_sha256':hashlib.sha256(p.read_bytes()).hexdigest()}
winner=max(layouts,key=lambda k:(layouts[k]['median'],layouts[k]['min'],-layouts[k]['anchors']))
assert winner=='row26', ('recorded training-selection invariant',winner)
Path('FROZEN.json').write_text(json.dumps({'layout':winner,'training':layouts,'holdout':[281,293,307,311,331,337],'packed_sha256':{k:hashlib.sha256(Path(k,'packed.json').read_bytes()).hexdigest() for k in ('adopted-run','base-run')}},indent=2)+'\n')
print('Held-out configuration is frozen:',winner)
