"""Generate a DPI binding from the pinned DP16KD declaration; no HDL model copy."""
from pathlib import Path
import sys

text=Path(sys.argv[1], 'cells_sim_ecp5.v').read_text()
start=text.index('module DP16KD(')
decl=text[start:text.index('endmodule',start)]
print('`include "common_sim.vh"\n`include "ccu2c_sim.vh"')
print(decl)
print('import "DPI-C" function int make_ram(input bit [20479:0] image, input string scope);')
print('import "DPI-C" function int clock_ram(input int handle, input bit rd, wr, '
      'input int rk, wk, value);')
print('integer plane; reg [1:0] q;')
image=','.join(f'INITVAL_{i:02X}' for i in reversed(range(64)))
print('initial begin')
for name,value in {
    'DATA_WIDTH_A':'2','DATA_WIDTH_B':'2','REGMODE_A':'"NOREG"','REGMODE_B':'"OUTREG"',
    'WRITEMODE_A':'"NORMAL"','WRITEMODE_B':'"NORMAL"',
}.items():
    print(f'  if ({name}!={value}) $fatal(1,"unexpected DP16KD {name}");')
print(f'  plane=make_ram({{{image}}}, $sformatf("%m"));')
print('end')
def bus(which):
    return '{19\'d0,'+','.join(f'AD{which}{i}' for i in reversed(range(1,14)))+'}'
print('always @(posedge CLKB) '
      f"q <= 2'(clock_ram(plane, CEB, WEA, {bus('B')}, {bus('A')}, {{30'd0,DIA1,DIA0}}));")
print('assign {DOB1,DOB0}=q;')
for p in [*(f'DOA{i}' for i in range(18)),*(f'DOB{i}' for i in range(2,18))]:
    print(f"assign {p}=1'b0;")
print('endmodule')
