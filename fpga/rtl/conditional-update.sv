// Technology-specific fused bit selection/subtract. Uses CCU2C's LUT4
// for selected-S XOR ~amount and its built-in LUT2 for ~amount.
// No outside wide select or duplicate arithmetic lane.
module ca_selected_subtract_ccu2c #(
  parameter integer W=64,
  parameter integer PAIRS=(W+1)/2,
  parameter integer PW=2*PAIRS
) (
  input wire latest,
  input wire [W-1:0] amount,base,prior,
  output wire [W-1:0] diff,
  output wire no_borrow
);
  wire [PW-1:0] a={{(PW-W){1'b0}},amount};
  wire [PW-1:0] b={{(PW-W){1'b0}},prior};
  wire [PW-1:0] c={{(PW-W){1'b0}},base};
  wire [PW-1:0] out;
  wire [PAIRS:0] carry;
  assign carry[0]=1'b1;
  for (genvar i=0;i<PAIRS;i=i+1) begin: carry_pair
    CCU2C #(.INIT0(16'h99a5),.INIT1(16'h99a5),
            .INJECT1_0("NO"),.INJECT1_1("NO")) logic_pair(
      .A0(a[2*i]),.B0(b[2*i]),.C0(c[2*i]),.D0(latest),
      .A1(a[2*i+1]),.B1(b[2*i+1]),.C1(c[2*i+1]),.D1(latest),
      .CIN(carry[i]),.S0(out[2*i]),.S1(out[2*i+1]),.COUT(carry[i+1])
    );
  end
  // In an odd-width instance, the high all-zero dummy bit propagates carry.
  assign diff=out[W-1:0];
  assign no_borrow=carry[PAIRS];
endmodule

// One optional effect per slot. W64/A13 uses 32 identical 8192×2 1R1W EBRs.
// RTL specifies two-edge sampled read; packed OUTREG remains a CAD gate.
module ca_slot_outreg_bank_ccu #(
  parameter integer W=64, A=13, INIT_BASE=15, XCOLL=0
) (
  input wire clk,rd_en,wr_en,
  input wire [A-1:0] rd_key,wr_key,
  input wire [W-1:0] wr_data,
  output reg [W-1:0] rd_data
);
  (* ram_style="block", no_rw_check *) reg [W-1:0] bank [0:(1<<A)-1];
  reg [W-1:0] sampled;
  // A named build image supplies one complete initial row per address.
`ifdef CA_INIT_MEM
  initial $readmemh("init.mem", bank, 0, (1<<A)-1);
`else
  initial for (integer k=0;k<(1<<A);k=k+1) bank[k]=W'(INIT_BASE+3*k);
`endif
  always @(posedge clk) if (wr_en) bank[wr_key]<=wr_data;
  always @(posedge clk) begin
    if (rd_en) sampled<=XCOLL&&wr_en&&rd_key==wr_key ? {W{1'bx}} : bank[rd_key];
    rd_data<=sampled;
  end
endmodule

module ca_optional_debit_ccu #(
  parameter integer W=64,A=13,INIT_BASE=15,XCOLL=0,SUPPRESS=1
) (
  input wire clk, reset, slot_valid,
  input wire [A-1:0] slot_key,
  input wire [W-1:0] slot_amount,
  output wire result_valid,result
);
  // The logical commit and its response occur on the fourth edge.
  // No transaction abort/reset in-flight; reset is startup or quiescent.
  reg [W-1:0] amount_q[0:3];
  reg [A-1:0] key_q[0:3];
  reg [3:0] valid_q, nonzero_q;
  reg match0;
  reg [1:0] match1;
  reg [2:0] match2;
  reg [2:0] match3;
  always @(posedge clk) begin
    amount_q[0]<=slot_amount;
    key_q[0]<=slot_key;
    for (integer j=1;j<4;j=j+1) begin
      amount_q[j]<=amount_q[j-1];
      key_q[j]<=key_q[j-1];
    end
    nonzero_q<={nonzero_q[2:0], |slot_amount};
    match0<=slot_key==key_q[3];
    match1<={match1[0],slot_key==key_q[2]};
    match2<={match2[1:0],slot_key==key_q[1]};
    match3<={match3[1:0],slot_key==key_q[0]};
    if (reset) valid_q<='0;
    else valid_q<={valid_q[2:0],slot_valid};
  end

  // Each age match above was compared at that request's input edge, before
  // the affected optional records' arithmetic/acceptance need be known.
  // Register the subtract result unconditionally as Tx data; enable only
  // actual positive successful modifications. A failed slot forwards no
  // dirty candidate; it does not write a separately muxed old word.
  reg tx_en=0;
  reg [A-1:0] tx_key;
  reg [W-1:0] tx_data;
  wire r1_new=tx_en&&match1[1];
  wire r2_new=tx_en&&match2[2];
  // Ready for the NEXT arithmetic interval, same edge as Tx record.
  reg latest=0;
  wire rd_request=valid_q[0]&&nonzero_q[0]&&!reset;
  wire bank_collision=rd_request&&tx_en&&match0;
  wire physical_rd=rd_request&&(!SUPPRESS||!bank_collision);
  wire [A-1:0] rd_key=key_q[0];
  wire [W-1:0] raw;
  ca_slot_outreg_bank_ccu #(.W(W),.A(A),.INIT_BASE(INIT_BASE),.XCOLL(XCOLL)) state_bank(
    clk,physical_rd,tx_en,rd_key,tx_key,tx_data,raw
  );

  reg r0_hit,r1_hit;
  reg [W-1:0] r0_word,r1_word,base;
  always @(posedge clk) begin
    // For slot i, physical i-4 write may collide at its R=i+1. At i+2,
    // W(i-3) is the next overriding record. At i+3 raw still belongs to i
    // before the output register accepts its successor; apply W(i-2).
    r0_word<=tx_data;
    r1_word<=r1_new ? tx_data : r0_word;
    base<=r2_new ? tx_data : (r1_hit ? r1_word : raw);
    if (reset) begin r0_hit<=0; r1_hit<=0; end
    else begin
      r0_hit<=bank_collision;
      r1_hit<=r1_new||r0_hit;
    end
  end
  `ifndef SYNTHESIS
  // Only for independent and pre-edge functional observation.
  wire [W-1:0] sword=latest ? tx_data : base;
  `endif
  wire [W-1:0] difference;
  wire no_borrow;
  ca_selected_subtract_ccu2c #(.W(W)) arithmetic(
    latest,amount_q[3],base,tx_data,difference,no_borrow
  );
  wire accepted=!nonzero_q[3]||no_borrow;
  wire write_effect=valid_q[3]&&nonzero_q[3]&&no_borrow;
  always @(posedge clk) begin
    if (reset) begin tx_en<=0; latest<=0; end
    else begin
      tx_en<=write_effect;
      latest<=write_effect&&match3[2];
    end
    tx_key<=key_q[3];
    tx_data<=difference;
  end

  reg [0:0] vout,bout;
  always @(posedge clk) begin
    if (reset) begin vout<='0; bout<='0; end
    else begin
      vout[0]<=valid_q[3];
      bout[0]<=valid_q[3]&&accepted;
    end
  end
  assign result_valid=vout[0];
  assign result=bout[0];
endmodule
