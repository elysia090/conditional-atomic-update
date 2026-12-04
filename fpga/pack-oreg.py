"""Absorb the 64 fabric read registers into the single 32×2 EBR store."""
import json
from collections import Counter, defaultdict

CORE = 'core.b[0].unit.'
PLANES = [f'{CORE}store.mem.0.{p}' for p in range(32)]


def require(condition, where):
    if not condition:
        raise ValueError(f'cannot absorb the read registers: {where}')


def pack(design):
    top = design['modules']['ca_stripe_ingress']
    cells, nets = top['cells'], top['netnames']
    require({n for n, c in cells.items() if c['type'] == 'DP16KD'} == set(PLANES),
            'expected exactly 32 two-bit planes of the one 64-bit store')

    # Aliases may disappear in synthesis, but every surviving alias must agree
    # in *bit order*. A set of 64 wires is not a proof of a 64-bit word.
    aliases = [nets[CORE + n]['bits'] for n in ('raw', 'store.q', 'cold.a', 'cold.aa')
               if CORE + n in nets]
    require(aliases and all(bits == aliases[0] for bits in aliases), 'read word aliases')
    read_word = aliases[0]
    require(len(read_word) == len(set(read_word)) == 64, 'read word width or duplicate bits')

    outputs = {b for p in top['ports'].values() if p['direction'] == 'output' for b in p['bits']}
    sinks = defaultdict(list)
    for name, cell in cells.items():
        for pin, bits in cell['connections'].items():
            if cell['port_directions'][pin] == 'input':
                for b in bits:
                    if isinstance(b, int):
                        sinks[b].append((name, pin))

    absorbed = set()
    for plane, name in enumerate(PLANES):
        ram = cells[name]
        p, pins = ram['parameters'], ram['connections']
        require(p['REGMODE_A'] == p['REGMODE_B'] == 'NOREG' and p['GSR'] == 'DISABLED'
                and int(p['DATA_WIDTH_A'], 2) == int(p['DATA_WIDTH_B'], 2) == 2, name)
        require(pins['CLKA'] == pins['CLKB'] and pins['OCEB'] == ['1']
                and pins['RSTB'] == pins['WEB'] == ['0'], f'{name}: port B controls')

        # Do not silently change a second consumer or use an output disabled by x2 mode.
        for pin, bits in pins.items():
            if pin.startswith(('DOA', 'DOB')) and pin not in ('DOB0', 'DOB1'):
                require(not any(b in outputs or b in sinks for b in bits if isinstance(b, int)),
                        f'{name}.{pin}: unexpectedly used output')

        for lane in range(2):
            pin = f'DOB{lane}'
            [wire] = pins[pin]
            require(isinstance(wire, int) and wire not in outputs and len(sinks[wire]) == 1,
                    f'{name}.{pin}: expected a private single-consumer wire')
            ff, port = sinks[wire][0]
            reg = cells[ff]
            require(port == 'DI' and reg['type'] == 'TRELLIS_FF' and ff not in absorbed,
                    f'{name}.{pin}: expected a dedicated read FF')
            q, f = reg['connections'], reg['parameters']
            require(q['CLK'] == pins['CLKB'] and q['DI'] == [wire] and q['LSR'] == ['0']
                    and f['CLKMUX'] == 'CLK' and f['CEMUX'].strip() == '1'
                    and f['GSR'] == 'DISABLED' and f['LSRMUX'] == 'LSR', ff)
            index = 2 * plane + lane
            require(q['Q'] == [read_word[index]], f'{name}.{pin}: not read_word[{index}]')
            pins[pin] = q['Q']
            absorbed.add(ff)

        p['REGMODE_B'] = 'OUTREG'
        p['WRITEMODE_A'] = p['WRITEMODE_B'] = 'NORMAL'

    for name in absorbed:
        del cells[name]
    print('verified', len(PLANES), 'x2 OUTREG; external FF absorbed', len(absorbed),
          Counter(c['type'] for c in cells.values()))


if __name__ == '__main__':
    with open('mapped.json') as src:
        design = json.load(src)
    pack(design)
    with open('packed.json', 'w') as dst:
        json.dump(design, dst)
