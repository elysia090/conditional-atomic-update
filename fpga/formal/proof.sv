module proof(input clk);parameter W=64,A=13;reg reset=1;always @(posedge clk)reset<=0;
 (* anyconst *) reg[A-1:0] watched;
 (* anyseq *) reg v;(* anyseq *) reg[A-1:0] k;(* anyseq *) reg[W-1:0] x;
 wire rv,b,wr,rd;wire[A-1:0] wk;wire[W-1:0] wd,row;
 ca_conditional_update_l2 #(.W(W),.A(A)) dut(clk,reset,v,k,x,rv,b,watched,row,wr,rd,wk,wd);
endmodule
