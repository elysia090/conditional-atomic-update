// FPGA candidate: each state stripe is (zero-in difference D0[7:0],
// incoming borrow u). State value in this stripe is (D0-u) mod 256.
// No canonical word, next-table transfer, or per-bit zero reconstruction
// in the recurrent second stage. W is a positive multiple of 8.
// For W=64/K=8192 the store is 4 depth banks × 8 DP16KD at 2048×9.
module ca_residue8_lane #(
  parameter integer W=64, N=W/8
) (
  input wire clk,capture,impossible,
  input wire [9*N-1:0] state_word,
  input wire [W-1:0] amount,
  output wire accepted,
  output wire [9*N-1:0] result_word
);
  reg [N-1:0] prop,gen_b;
  reg wide;
  always @(posedge clk) if (capture) wide<=impossible;
  wire [N:0] borrow_sum={1'b0,gen_b}+{1'b0,(gen_b|prop)};
  wire [N-1:0] borrow_in=borrow_sum[N-1:0]^prop;
  assign accepted=!(wide||borrow_sum[N]);
  for (genvar g=0;g<N;g=g+1) begin: lane_strip
    wire [7:0] d=state_word[9*g+:8], t=amount[8*g+:8];
    wire u=state_word[9*g+8];
    // Low bit 1+~u supplies native subtract cin. Only the group G flag
    // needs an explicit modular-wrap repair; the residue is already right.
    wire [9:0] q={1'b0,d,1'b1}+{1'b0,~t,~u};
    reg [7:0] next_d;
    always @(posedge clk) if (capture) begin
      next_d<=q[8:1];
      gen_b[g]<=!q[9] && !(u&&(d==8'd0));
      prop[g]<=g==0 ? 1'b0 : q[8:1]==8'd0;
    end
    assign result_word[9*g+:9]={borrow_in[g],next_d};
  end
endmodule

module ca_residue8_depth #(
  parameter integer W=64, A=11, ID=0, INIT_BASE=15, XCOLL=0,
  parameter integer R=9*(W/8)
) (
  input wire clk,rd_en,wr_en,
  input wire [A-1:0] rd_key,wr_key,
  input wire [R-1:0] wr_data,
  output reg [R-1:0] rd_data
);
  (* ram_style="block", no_rw_check *) reg [R-1:0] bank[0:(1<<A)-1];
  reg [R-1:0] sampled;
  function automatic [R-1:0] encode_init(input integer idx);
    reg [W-1:0] value;
    begin
      value=W'(INIT_BASE+3*(idx+ID*(1<<A)));
      for (integer g=0;g<W/8;g=g+1)
        encode_init[9*g+:9]={1'b0,value[8*g+:8]};
    end
  endfunction
  initial for (integer i=0;i<(1<<A);i=i+1) bank[i]=encode_init(i);
  always @(posedge clk) if (wr_en) bank[wr_key]<=wr_data;
  always @(posedge clk) begin
    if (rd_en) sampled<=XCOLL&&wr_en&&wr_key==rd_key ? {R{1'bx}} : bank[rd_key];
    rd_data<=sampled;
  end
endmodule

module ca_residue8_store #(
  parameter integer W=64,A=13,BA=11,INIT_BASE=15,XCOLL=0,
  parameter integer R=9*(W/8), BANKS=(1<<(A-BA))
) (
  input wire clk,rd_en,
  input wire [A-1:0] rd_key,wr_key,
  input wire [BANKS-1:0] rd_bank,wr_active,
  input wire [R-1:0] wr_data,
  output wire [R-1:0] rd_data
);
  reg [BANKS-1:0] bank_id_sample, bank_id_out;
  wire [R-1:0] branch [0:BANKS-1];
  for (genvar b=0;b<BANKS;b=b+1) begin: depth
    wire [R-1:0] part_out;
    ca_residue8_depth #(.W(W),.A(BA),.ID(b),.INIT_BASE(INIT_BASE),.XCOLL(XCOLL)) part(
      clk,rd_en&&rd_bank[b],wr_active[b],rd_key[BA-1:0],wr_key[BA-1:0],wr_data,part_out
    );
    always @(posedge clk) begin
      if (rd_en) bank_id_sample[b]<=rd_bank[b];
      bank_id_out[b]<=bank_id_sample[b];
    end
    assign branch[b]=part_out&{R{bank_id_out[b]}};
  end
  if (BANKS==1) begin: no_depth_mux
    assign rd_data=depth[0].part_out;
  end else begin: bank_mux
    for (genvar n=0;n<R;n=n+1) begin: bit_out
      wire [BANKS-1:0] terms;
      for (genvar b=0;b<BANKS;b=b+1) begin: all_banks
        assign terms[b]=branch[b][n];
      end
      assign rd_data[n]=|terms;
    end
  end
endmodule

module ca_pair_residue8 #(
  parameter integer W=64, A=13, BANK_A=(A<11 ? A : 11),
  parameter integer INIT_BASE=15, XCOLL=0, SUPPRESS=1
) (
  input wire clk, reset, slot_valid,
  input wire [A-1:0] slot_key,
  input wire [W-1:0] slot_amount,
  output reg result_valid,result
);
  localparam integer R=9*(W/8), BANKS=1<<(A-BANK_A);
  function automatic [BANKS-1:0] bank_at(input [A-1:0] full_key);
    bank_at=BANKS'(1)<<(full_key>>BANK_A);
  endfunction
  reg [BANKS-1:0] rd_bank, tx_active, pending_active;
  // W must be a positive multiple of 8; exact ECP5 design W=64.
  // F: collect lane1 (lane0 was captured F-1). Read at F,F+1. Repaired
  // exact entry at F+4. Arithmetic cut F+5, logical commit F+6.
  reg odd;
  reg [2:0] live;
  wire collect=odd && !reset;
  wire read0=collect;
  wire read1=!odd && live[0] && !reset;
  wire enter=collect && live[1];
  wire cut=!odd && live[2] && !reset;
  wire commit=collect && live[2];
  always @(posedge clk) begin
    if (reset) begin odd<=0; live<=0; end
    else begin
      odd<=!odd;
      if (collect) live<={live[1:0],1'b1};
    end
  end

  // Fixed-age payload, no x/y/z in the key pipe. At F+4 the two amounts
  // are at taps 5 and 4. Younger amounts can enter every clock.
  reg [W-1:0] amount_q [0:5];
  always @(posedge clk) amount_q[0]<=slot_valid ? slot_amount : '0;
  for (genvar k=1;k<6;k=k+1) begin: age_amount
    always @(posedge clk) amount_q[k]<=amount_q[k-1];
  end

  // Four falling-in-age pieces of the exact unsigned W+1-bit x+y.
  // The first two strips hold two pair epochs; rest hold one. Never stage
  // a full progressively grown word. A zero-width strip carries through.
  wire [4:0] z_carry;
  wire [W-1:0] joint_amount;
  assign z_carry[0]=1'b0;
  for (genvar g=0;g<4;g=g+1) begin: prep_sum
    localparam integer LO=(W*g)/4, LEN=(W*(g+1))/4-LO;
    localparam PHASE=(g%2)!=0;
    reg carry_q;
    assign z_carry[g+1]=carry_q;
    if (LEN==0) begin: empty
      always @(posedge clk) if (odd==PHASE) carry_q<=z_carry[g];
    end else begin: piece
      wire [W-1:0] x=amount_q[g+1], y=amount_q[g];
      // Low bit 1+cin injects carry into real bit zero without a second
      // arithmetic expression/chain. LEN-bit data plus a genuine overflow.
      wire [LEN+1:0] plus={1'b0,x[LO+:LEN],1'b1}+{1'b0,y[LO+:LEN],z_carry[g]};
      reg [LEN-1:0] fresh;
      always @(posedge clk) if (odd==PHASE) begin
        fresh<=plus[LEN:1];
        carry_q<=plus[LEN+1];
      end
      if (g<2) begin: two_epochs
        reg [LEN-1:0] older;
        always @(posedge clk) if (odd==PHASE) older<=fresh;
        assign joint_amount[LO+:LEN]=older;
      end else begin: one_epoch
        assign joint_amount[LO+:LEN]=fresh;
      end
    end
  end

  // One registered port address equals the previous slot's key for BOTH reads.
  // Phase mux is not on the EBR address path.
  wire [A-1:0] in_key=slot_valid ? slot_key : {A{1'b0}};
  reg [A-1:0] rd_key;
  reg in_valid_q;
  typedef struct packed {
    logic [A-1:0] k0,k1;
    logic v0,v1,same;
  } keys_t;
  keys_t ka,kb,kc;
  always @(posedge clk) begin
    rd_key<=in_key;
    rd_bank<=bank_at(in_key);
    in_valid_q<=slot_valid;
    if (collect) begin
      ka<={rd_key,in_key,in_valid_q,slot_valid,rd_key==in_key};
      kb<=ka;
      kc<=kb;
    end
  end

  reg [R-1:0] exact0,exact1;
  reg pos_x,pos_y;
  always @(posedge clk) if (cut) begin
    pos_x<=|amount_q[5];
    pos_y<=|amount_q[4];
  end
  wire accept_x,accept_y,accept_z;
  wire [R-1:0] result_x,result_y,result_z;
  ca_residue8_lane #(.W(W)) x_lane(
    clk,cut,1'b0,exact0,amount_q[5],accept_x,result_x
  );
  ca_residue8_lane #(.W(W)) y_lane(
    clk,cut,1'b0,exact1,amount_q[4],accept_y,result_y
  );
  ca_residue8_lane #(.W(W)) joint_lane(
    clk,cut,z_carry[4],exact0,joint_amount,accept_z,result_z
  );

  wire joint=kc.same&&accept_z;
  wire next_bit=joint || (accept_y && !(kc.same&&accept_x));
  wire wr0=(pos_x&&accept_x) || (kc.same&&pos_y&&next_bit);
  wire wr1=!kc.same&&pos_y&&accept_y;
  // Only two shared chosen residue words. Forwarding no longer depends
  // directly on the identity of a speculative arithmetic lane.
  wire [R-1:0] word0=joint ? result_z : (accept_x ? result_x : result_y);
  wire [R-1:0] word1=result_y;

  // Physical side consumes pre-edge Tx, including a concurrent new logical
  // commit. Its data/address/enable other than quiescent reset are FF outputs.
  reg tx_en=0, pending_en=0, tail_phase, tail_valid,tail_bit;
  reg [A-1:0] tx_key,pending_key;
  reg [R-1:0] tx_data,pending_data;
  always @(posedge clk) begin
    if (reset) begin
      tx_en<=0; pending_en<=0; tail_phase<=0; tail_valid<=0; tail_bit<=0;
      tx_active<='0; pending_active<='0;
      result_valid<=0; result<=0;
    end else begin
      tail_phase<=commit;
      result_valid<=commit ? kc.v0 : (tail_phase&&tail_valid);
      result<=commit ? accept_x : tail_bit;
      if (commit) begin
        tx_en<=wr0; tx_key<=kc.k0; tx_data<=word0;
        pending_en<=wr1; pending_key<=kc.k1; pending_data<=word1;
        tx_active<=bank_at(kc.k0)&{BANKS{wr0}};
        pending_active<=bank_at(kc.k1)&{BANKS{wr1}};
        tail_valid<=kc.v1; tail_bit<=next_bit;
      end else begin
        tx_en<=pending_en; tx_key<=pending_key; tx_data<=pending_data;
        pending_en<=0;
        tx_active<=pending_active; pending_active<='0;
      end
    end
  end

  function automatic [1:0] against(input [A-1:0] k,k0,k1);
    against={k==k1,k==k0};
  endfunction
  // Store equality early, not equality followed by a wide 64-bit repair.
  // At F-1 pending is the Tx that F will consume. At F the new commit
  // addresses are exactly next cycle's R1 Tx and Pending addresses.
  reg r0_bus, r0_bubble;
  reg [1:0] r0_eq,r1_eq,a0_eq,a1_eq,b0_eq,b1_eq;
  always @(posedge clk) begin
    if (!odd) begin
      r0_bus<=in_key==pending_key;
      r0_bubble<=pending_en;
      r0_eq<=against(in_key,kc.k0,kc.k1);
      a0_eq<=against(ka.k0,kc.k0,kc.k1);
      a1_eq<=against(ka.k1,kc.k0,kc.k1);
      b0_eq<=against(kb.k0,kc.k0,kc.k1);
      b1_eq<=against(kb.k1,kc.k0,kc.k1);
    end else begin
      r1_eq<=against(in_key,kc.k0,kc.k1);
    end
  end
  wire r0_collision=read0 && r0_bubble && r0_bus;
  wire r1_collision=read1 && tx_en && r1_eq[0];
  wire bank_collision=r0_collision || r1_collision;
  wire duplicate_read1=read1&&ka.same;
  wire physical_rd=(read0||(read1&&!duplicate_read1)) && (!SUPPRESS||!bank_collision);
  wire [R-1:0] raw;
  ca_residue8_store #(.W(W),.A(A),.BA(BANK_A),.INIT_BASE(INIT_BASE),.XCOLL(XCOLL)) state_bank(
    clk,physical_rd,rd_key,tx_key,rd_bank,tx_active,tx_data,raw
  );

  function automatic [R-1:0] merge_word(
    input [R-1:0] base,w0,w1, input [1:0] hit
  );
    // Each newer commit writes at most one value per row. Use its one-hot
    // masks, with old data only on miss. This also kills an X from the EBR
    // when a correctness test intentionally reads during a collision.
    merge_word=(base&{R{~|hit}})|(w0&{R{hit[0]}})|(w1&{R{hit[1]}});
  endfunction
  wire [1:0] enabled=commit ? {wr1,wr0}:2'b00;
  wire [1:0] hit_r0=r0_eq&enabled, hit_r1=r1_eq&{pending_en,tx_en};
  wire [1:0] hit_a0=a0_eq&enabled, hit_a1=a1_eq&enabled;
  wire [1:0] hit_b0=b0_eq&enabled, hit_b1=b1_eq&enabled;

  reg r0_fix_hit,r1_fix_hit,r1_issued,base1_ready;
  reg [R-1:0] r0_fix,r1_fix,base0,base1;
  always @(posedge clk) begin
    if (reset) begin
      r0_fix_hit<=0; r1_fix_hit<=0; r1_issued<=0; base1_ready<=0;
    end else begin
      r1_issued<=read1;
      base1_ready<=r1_issued;
      if (read0) begin
        r0_fix_hit<=r0_collision||(|hit_r0);
        r0_fix<=merge_word(tx_data,word0,word1,hit_r0);
      end
      if (read1) begin
        r1_fix_hit<=|hit_r1;
        r1_fix<=hit_r1[1] ? pending_data : tx_data;
      end
      if (r1_issued) begin
        base0<=merge_word(r0_fix_hit ? r0_fix : raw,word0,word1,hit_a0);
        r1_fix_hit<=r1_fix_hit||(|hit_a1);
        r1_fix<=merge_word(r1_fix,word0,word1,hit_a1);
      end
      // R0 has reached the same S_(i-1) view. A same-row R1 never reads EBR.
      if (base1_ready) base1<=kb.same ? base0 : (r1_fix_hit ? r1_fix : raw);
      if (enter) begin
        exact0<=merge_word(base0,word0,word1,hit_b0);
        exact1<=merge_word(base1,word0,word1,hit_b1);
      end
    end
  end
endmodule

