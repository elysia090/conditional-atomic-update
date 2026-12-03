`timescale 1ns/1ps
// No core/RAM pokes: the synthesized production input image is the sole source of initial state.
module tb_initial_image;
  reg clk=0, reset=1, valid=0; always #5 clk=~clk;
  reg [12:0] key=0; reg [63:0] amt=0; wire rv,res;
  ca_conditional_update_l2 d(.clk(clk),.reset(reset),.slot_valid(valid),.slot_key(key),.slot_amount(amt),.result_valid(rv),.result(res));
  reg [63:0] s[0:8191],initial_balance[0:8191]; reg [2:0] pv=0,pb=0; integer slots=0;
  task automatic cycle(input reg vin,input [12:0] k,input [63:0] x);
    reg ok;
    begin
      @(negedge clk);valid=vin;key=k;amt=x;ok=vin&&(s[k]>=x);
      if(ok)s[k]=s[k]-x;
      pv={pv[1:0],vin};pb={pb[1:0],ok};@(posedge clk);#1;
      if(rv!==pv[2] || res!==pb[2])$fatal(1,"cycle %0d key=%d x=%h",slots,k,x);
      slots=slots+1;
    end
  endtask
  initial begin
    $readmemh("balances.mem",initial_balance);
    for(integer k=0;k<8192;k=k+1)s[k]=initial_balance[k];
    repeat(2)@(posedge clk);#1;reset=0;
    for(integer k=0;k<8192;k=k+1)begin
      cycle(1,k,initial_balance[k]);cycle(1,k,1);cycle(1,k,0);
    end
    repeat(6)cycle(0,0,0);
    for(integer k=0;k<8192;k=k+1)if(d.peek(k)!==~s[k])$fatal(1,"state %0d",k);
    $display("PASS: %0d no-poke slots, all 8192 custom initial rows accepted exactly, immediate overdraw rejected, zero accepted; all final balances exact.",slots);
    $finish;
  end
endmodule
