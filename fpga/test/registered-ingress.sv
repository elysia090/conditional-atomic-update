// OOC evidence harness: expose the synchronous producer, including the
// L3-critical producer-to-EBR CE/address path. The inner acceptance edge
// still defines L3; use the identical source register on the L4 control.
module ca_optional_debit_l3_read_valid_ingress #(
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
  ca_optional_debit_ccu_l3_read_valid #(.W(W),.A(A)) core(
    clk,reset,pv,pk,pa,result_valid,result
  );
endmodule
