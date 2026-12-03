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
  `ifdef CA_INIT_MEM
  initial $readmemh("init.mem",bank,0,(1<<A)-1);
  `else
  initial for (integer k=0;k<(1<<A);k=k+1) bank[k]=W'(INIT_BASE+3*k);
  `endif
  always @(posedge clk) if (wr_en) bank[wr_key]<=wr_data;
  always @(posedge clk) begin
    if (rd_en) sampled<=XCOLL&&wr_en&&rd_key==wr_key ? {W{1'bx}} : bank[rd_key];
    rd_data<=sampled;
  end
endmodule

// Exact three-LUT4 decision for a 13-bit physical 1R1W row.  No inferred
// key path, no I/O register retiming and no speculative reads or writes.
// Every pair of address bits fits one LUT, including the odd zero-padded pair.
module ca_ce13 #(parameter integer A=13)(input wire [A-1:0] key,previous, input wire write_valid,read_valid,reset, output wire ce);
 wire [13:0] a={{(14-A){1'b0}},key}, b={{(14-A){1'b0}},previous};
 wire [6:0] eqp;
 for(genvar i=0;i<7;i=i+1) begin: pairs
   LUT4 #(.INIT(16'h9009)) key_pair(.A(a[2*i]),.B(b[2*i]),.C(a[2*i+1]),.D(b[2*i+1]),.Z(eqp[i]));
 end
 wire g0,g1;
 LUT4 #(.INIT(16'h8000)) lower(.A(eqp[0]),.B(eqp[1]),.C(eqp[2]),.D(eqp[3]),.Z(g0));
 LUT4 #(.INIT(16'h8000)) upper(.A(eqp[4]),.B(eqp[5]),.C(eqp[6]),.D(write_valid),.Z(g1));
 // A=lower B=upper C=read_valid D=reset
 LUT4 #(.INIT(16'h0070)) select_ce(.A(g0),.B(g1),.C(read_valid),.D(reset),.Z(ce));
endmodule

// Fixed three-edge response. All valid slots may read; zero debits do not write.
module ca_optional_debit_ccu_l3_read_valid #(
  parameter integer W=64,A=13,INIT_BASE=15,XCOLL=0,SUPPRESS=1
) (
  input wire clk, reset, slot_valid,
  input wire [A-1:0] slot_key,
  input wire [W-1:0] slot_amount,
  output wire result_valid,result
);
  reg [W-1:0] amount_q[0:2];
  reg [A-1:0] key_q[0:2];
  reg [2:0] valid_q;
  reg match3;
  reg [1:0] match2;
  reg [1:0] match1;
  always @(posedge clk) begin
    amount_q[0]<=slot_amount;
    key_q[0]<=slot_key;
    for (integer j=1;j<3;j=j+1) begin
      amount_q[j]<=amount_q[j-1];
      key_q[j]<=key_q[j-1];
    end
    match3<=slot_key==key_q[2];
    match2<={match2[0],slot_key==key_q[1]};
    match1<={match1[0],slot_key==key_q[0]};
    if (reset) valid_q<='0;
    else valid_q<={valid_q[1:0],slot_valid};
  end

  reg tx_en=0;
  reg [A-1:0] tx_key;
  reg [W-1:0] tx_data;
  reg latest=0;

  // This is a real pre-acceptance path from the synchronous producer and
  // the previous write record to the bank; it must be timed, not waived.
  wire physical_wr=tx_en&&!reset;
  wire rd_request=slot_valid&&!reset;
  wire bank_collision=physical_wr&&(slot_key==tx_key);
  wire physical_rd;
  if (A<=13 && SUPPRESS) begin: factored
    ca_ce13 #(.A(A)) ctl(slot_key,tx_key,tx_en,slot_valid,reset,physical_rd);
  end else assign physical_rd=rd_request&&(!SUPPRESS||!bank_collision);
  wire [A-1:0] rd_key=slot_key;
  wire [W-1:0] raw;
  ca_slot_outreg_bank_ccu #(.W(W),.A(A),.INIT_BASE(INIT_BASE),.XCOLL(XCOLL)) state_bank(
    clk,physical_rd,physical_wr,rd_key,tx_key,tx_data,raw
  );

  // On entry to e0 the write belongs to i-4, e1 to i-3, and e2 to i-2.
  // Already-published i-1 reaches the fused arithmetic from e2 to e3.
  wire w1_new=tx_en&&match3;
  wire w2_new=tx_en&&match2[1];
  reg w0_hit,w1_hit;
  reg [W-1:0] w0_word,w1_word,base;
  always @(posedge clk) begin
    w0_word<=tx_data;
    w1_word<=w1_new ? tx_data : w0_word;
    base<=w2_new ? tx_data : (w1_hit ? w1_word : raw);
    if (reset) begin w0_hit<=0; w1_hit<=0; end
    else begin w0_hit<=SUPPRESS ? !physical_rd : bank_collision; w1_hit<=w1_new||w0_hit; end
  end

  wire [W-1:0] difference;
  wire no_borrow;
  ca_selected_subtract_ccu2c #(.W(W)) arithmetic(
    latest,amount_q[2],base,tx_data,difference,no_borrow
  );
  // All valid slots have an exact balance, even x=0. If no-op writes
  // are elided, qualify only the final write, not the EBR setup path.
  wire accepted=no_borrow;
  wire write_effect=valid_q[2]&&no_borrow&&(|amount_q[2]);
  always @(posedge clk) begin
    if (reset) begin tx_en<=0; latest<=0; end
    else begin
      tx_en<=write_effect;
      latest<=write_effect&&match1[1];
    end
    tx_key<=key_q[2];
    tx_data<=difference;
  end

  reg [0:0] outv,outb;
  always @(posedge clk) begin
    if (reset) begin outv<='0; outb<='0; end
    else begin
      outv[0]<=valid_q[2]; outb[0]<=valid_q[2]&&accepted;
    end
  end
  assign result_valid=outv[0];
  assign result=outb[0];
endmodule
