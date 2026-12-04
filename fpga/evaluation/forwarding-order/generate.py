"""Create the isolated one-ALU debit-only comparator and matching proof view."""
from pathlib import Path
import subprocess
base = Path('adopted-224a6c5/fpga')
p = base/'rtl/conditional-update.sv'
proof = subprocess.check_output(
    ['patch','--quiet','--fuzz=0','--output=-',str(p),str(base/'formal/watch-row.patch')], text=True
)
old = ''' // Resolve cold/older in the native carry cell while latest is evaluated independently.'''
end = ''' always @(posedge clk)qualnz<=nz1;'''
block = ''' // Conventional full-state forwarding: arbitrate the same older/RAM values
 // as the other arm, then give the immediately previous accepted value priority.
 // Fuse the last mux with each native carry cell; there is only one sum/borrow
 // chain and no post-arithmetic 64-bit selection on success.
 wire [W-1:0] backing_word = hasold ? older : raw;
 wire hot = eq1q && answer;
 wire [W-1:0] sum;
 wire overflow, active = v1 && !reset, next_answer;
 ca_sum2_select #(.W(W)) arithmetic(x1,backing_word,latest,hot,sum,overflow);
 // Same terminal carry qualification as the adopted design, once rather than
 // separately per lane. An ignored speculative sum needs no extra output mux.
 CCU2C #(.INIT0(16'hf00f),.INIT1(16'hffff),.INJECT1_0("NO"),.INJECT1_1("NO")) answer_tail(
   .CIN(overflow),.A0(1'b1),.B0(1'b0),.C0(active),.D0(1'b1),
   .A1(1'b0),.B1(1'b0),.C1(1'b0),.D1(1'b0),.S1(next_answer));
 reg [W-1:0] state_q;
 reg answer_q;
 assign latest=state_q;
 assign answer=answer_q;
 always @(posedge clk) begin
   state_q<=sum;
   answer_q<=next_answer;
   qualnz<=nz1;
 end'''
def change(s):
    a=s.index(old); b=s.index(end,a)+len(end)
    return s[:a]+block+s[b:]
Path('baseline.sv').write_text(change(p.read_text()))
new=change(proof)
term='(hot?branch_ok[1]:branch_ok[0])'
assert new.count(term)==1
Path('proof/proofview.sv').write_text(new.replace(term,'next_answer'))
