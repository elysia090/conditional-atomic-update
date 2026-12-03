// Matched synchronous producer. It times address/CE ingress, outside the core's two response edges.
module ca_stripe_ingress #(
  parameter integer W=64,A=13
) (
  input wire clk,reset,slot_valid,
  input wire [A-1:0] slot_key,
  input wire [W-1:0] slot_amount,
  output wire result_valid,result
);
  reg pv;
  reg [A-1:0] pk;
  reg [W-1:0] pa;
  always @(posedge clk) begin
    if (reset) pv<=0;
    else pv<=slot_valid;
    pk<=slot_key; pa<=slot_amount;
  end
  ca_conditional_update_l2 #(.W(W),.A(A)) core(
    clk,reset,pv,pk,pa,result_valid,result
  );
endmodule

