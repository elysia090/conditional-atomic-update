// Common synchronous one-bank shell for both pair arithmetic variants.
// The first hardware experiment fixes unsigned amount width to state width.
module ca_bank_1r1w #(
  parameter integer W=64, A=6, INIT_BASE=15, XCOLL=0
) (
  input  wire clk, rd_en, wr_en,
  input  wire [A-1:0] rd_key, wr_key,
  input  wire [W-1:0] wr_data,
  output reg [W-1:0] rd_data
);
  (* ram_style="block", no_rw_check *) reg [W-1:0] bank [0:(1<<A)-1];
  initial for (integer i=0; i<(1<<A); i=i+1) bank[i]=W'(INIT_BASE+3*i);
  always @(posedge clk) if (wr_en) bank[wr_key] <= wr_data;
  // XCOLL=1 is a four-state simulation control; actual fit uses XCOLL=0.
  always @(posedge clk) if (rd_en)
    rd_data <= XCOLL && wr_en && wr_key==rd_key ? {W{1'bx}} : bank[rd_key];
endmodule

module ca_pair_ab #(
  parameter integer W=64, A=6, CHUNK=8,
  parameter integer CHUNKS=(W+CHUNK-1)/CHUNK,
  parameter integer PREP=CHUNKS+3,
  parameter integer GROUP4=1, INIT_BASE=15, XCOLL=0
) (
  input  wire clk, reset, slot_valid,
  input  wire [A-1:0] slot_key,
  input  wire [W-1:0] slot_amount,
  output reg result_valid, result
);
  localparam integer N=(W+1)/2;
  typedef struct packed {
    logic mark, v0, v1;
    logic [A-1:0] k0, k1;
    logic [W-1:0] x, y, z;
    logic carry, pos_x, pos_y, same;
    logic [1:0] prior_y;
    logic [3:0] prior, older;
    logic oldest0;
  } frame_t;
  reg odd, first_valid;
  reg [A-1:0] first_key;
  reg [W-1:0] first_amount;
  reg [2*A-1:0] key1,key2,key3;
  reg key1_same;
  wire [A-1:0] k1 = slot_valid ? slot_key : {A{1'b0}};
  wire [W-1:0] y = slot_valid ? slot_amount : {W{1'b0}};
  function automatic [3:0] eq2(input [A-1:0] a,b, input [2*A-1:0] keys);
    eq2 = {b==keys[2*A-1:A],b==keys[A-1:0],a==keys[2*A-1:A],a==keys[A-1:0]};
  endfunction

  frame_t incoming;
  // Packed vectors for Yosys front-end compatibility; split each pipe cell locally.
  localparam integer FW=$bits(incoming);
  reg [FW-1:0] pipe [0:PREP+1];
  always @* begin
    incoming = '0;
    incoming.mark = odd;
    incoming.v0 = first_valid;
    incoming.v1 = slot_valid;
    incoming.k0 = first_key;
    incoming.k1 = k1;
    incoming.x = first_amount;
    incoming.y = y;
    incoming.prior = eq2(first_key,k1,key1);
    incoming.older = eq2(first_key,k1,key2);
    incoming.oldest0 = first_key==key3[2*A-1:A];
    incoming.same = first_key==k1;
    incoming.prior_y[0] = (incoming.prior[0] && key1_same) || (!incoming.prior[0] && incoming.prior[1]);
    incoming.prior_y[1] = (incoming.prior[2] && key1_same) || (!incoming.prior[2] && incoming.prior[3]);
  end
  always @(posedge clk) begin
    if (reset) begin
      odd<=1'b0; first_valid<=1'b0; first_key<='0; first_amount<='0;
      key1<='0; key2<='0; key3<='0; key1_same<=1'b0; pipe[0]<='0;
    end else begin
      odd <= !odd;
      pipe[0] <= incoming;
      if (odd) begin
        key3 <= key2; key2 <= key1; key1 <= {k1,first_key}; key1_same <= incoming.same;
      end else begin
        first_valid <= slot_valid; first_key <= k1; first_amount <= y;
      end
    end
  end

  // No single full-width sum is hidden in the preprocessor.
  for (genvar s=1;s<=PREP+1;s=s+1) begin: amount_pipeline
    if (s<=CHUNKS) begin: add_chunk
      localparam integer LO=(s-1)*CHUNK;
      localparam integer SIZE=(W-LO)<CHUNK ? (W-LO) : CHUNK;
      localparam [W-1:0] FIELD=({W{1'b1}} >> (W-SIZE)) << LO;
      frame_t prev, next_frame;
      assign prev = pipe[s-1];
      wire [W-1:0] x_full=prev.x, y_full=prev.y;
      wire [SIZE:0] part = {1'b0,x_full[LO+:SIZE]}
                          + {1'b0,y_full[LO+:SIZE]} + prev.carry;
      wire [W-1:0] expanded = {{(W-SIZE){1'b0}},part[SIZE-1:0]};
      always @* begin
        next_frame = prev;
        next_frame.z = (prev.z & ~FIELD) | (expanded << LO);
        next_frame.carry = part[SIZE];
        next_frame.pos_x = prev.pos_x || (|x_full[LO+:SIZE]);
        next_frame.pos_y = prev.pos_y || (|y_full[LO+:SIZE]);
      end
      always @(posedge clk) pipe[s] <= reset ? '0 : next_frame;
    end else begin: delay_frame
      always @(posedge clk) pipe[s] <= reset ? '0 : pipe[s-1];
    end
  end

  frame_t ahead, at_cut, held, read0, read1, committing;
  assign ahead = pipe[PREP-1];
  assign at_cut = pipe[PREP];
  assign committing = pipe[PREP+1];
  assign read0 = pipe[GROUP4 ? PREP-4 : PREP-3];
  assign read1 = pipe[GROUP4 ? PREP-3 : PREP-2];
  wire end_pair = committing.mark;
  wire same = held.same;
  wire take_cut = at_cut.mark && !reset;
  reg tail_phase,tail_valid,tail_bit;
  wire [2:0] success;
  wire [3*W-1:0] word;
  wire a=success[0], b=success[1], c=success[2], C=same && c;
  wire out1=C || (b && !(same && a));
  wire write0=(a && held.pos_x) || (same && held.pos_y && (c || (b && !a)));
  wire write1=!same && b && held.pos_y;
  wire [W-1:0] wordx=word[0+:W], wordy=word[W+:W], wordz=word[2*W+:W];
  wire [W-1:0] first_or_joint=C ? wordz : wordx;
  wire [W-1:0] physical_word=(end_pair && a) ? first_or_joint : wordy;
  wire physical_we=!reset && ((end_pair && write0) || (tail_phase && write1));
  wire [A-1:0] physical_key=end_pair ? held.k0 : held.k1;
  reg pending2;
  reg [W-1:0] pending2_word;
  always @(posedge clk) begin
    if (reset) begin
      held <= '0; tail_phase<=1'b0; result_valid<=1'b0; result<=1'b0;
      tail_valid<=1'b0; tail_bit<=1'b0; pending2<=1'b0;
    end else begin
      if (take_cut) held <= at_cut;
      tail_phase <= end_pair;
      result_valid <= end_pair ? held.v0 : (tail_phase && tail_valid);
      result <= end_pair ? a : tail_bit;
      if (end_pair) begin
        tail_valid <= held.v1; tail_bit <= out1;
        pending2 <= write1; pending2_word <= wordy;
      end
    end
  end

  wire [W-1:0] ram_q;
  ca_bank_1r1w #(.W(W),.A(A),.INIT_BASE(INIT_BASE),.XCOLL(XCOLL)) state_bank(
    clk, (read0.mark || read1.mark) && !reset, physical_we,
    read0.mark ? read0.k0 : read1.k1, physical_key, physical_word, ram_q
  );
  wire [3*W-1:0] future_amount = {ahead.carry ? {W{1'b0}} : ahead.z, ahead.y, ahead.x};
  wire [2:0] ahead_hi = {ahead.carry,2'b00};
  reg [2:0] entry_hi;
  always @(posedge clk) if (ahead.mark) entry_hi <= ahead_hi;
  function automatic [W-1:0] choose_old(input q0);
    choose_old = q0 && a ? first_or_joint : wordy;
  endfunction
  function automatic hit_old(input [1:0] m);
    hit_old = (m[0] && write0) || (m[1] && write1);
  endfunction

  if (GROUP4) begin: group_path
    reg early_hit;
    reg [W-1:0] early_forward;
    wire [W-1:0] sample0 = early_hit ? early_forward : ram_q;
    reg [W-1:0] saved_r0;
    reg old_hit0,old_hit1,produce_base;
    reg [W-1:0] old0,old1;
    frame_t raw_frame;
    always @(posedge clk) begin
      if (reset) begin
        early_hit<=1'b0; old_hit0<=1'b0; old_hit1<=1'b0;
        produce_base<=1'b0; raw_frame<='0;
      end else begin
        if (read0.mark) begin
          early_hit<=tail_phase && read0.oldest0 && pending2;
          early_forward<=pending2_word;
        end
        produce_base<=read1.mark;
        if (read1.mark) begin
          saved_r0<=sample0;
          old_hit0<=end_pair && hit_old(read1.older[1:0]);
          old_hit1<=end_pair && hit_old(read1.older[3:2]);
          old0<=choose_old(read1.older[0]);
          old1<=choose_old(read1.older[2]);
          raw_frame<=read1;
        end
      end
    end
    wire [W-1:0] r0 = old_hit0 ? old0 : saved_r0;
    wire [W-1:0] r1 = old_hit1 ? old1 : ram_q;
    wire [3*W-1:0] raw_amount={raw_frame.carry ? {W{1'b0}} : raw_frame.z,raw_frame.y,raw_frame.x};
    reg [12*N-1:0] base, exact;
    wire [36*N-1:0] next_tables;
    for (genvar dst=0;dst<3;dst=dst+1) begin: target
      localparam integer KEY_SLOT=dst==1 ? 1 : 0;
      wire [2*N-1:0] state_pad={{(2*N-W){1'b0}},dst==1 ? r1 : r0};
      wire [2*N-1:0] amt_pad={{(2*N-W){1'b0}},raw_amount[dst*W+:W]};
      wire [4*N-1:0] raw;
      for (genvar i=0;i<N;i=i+1) begin: local_table
        ca_pair_table2 t(state_pad[2*i+:2],amt_pad[2*i+:2],raw[4*i+:4]);
      end
      wire q0=ahead.prior[2*KEY_SLOT];
      wire sel_x=end_pair && q0 && a;
      wire sel_y=end_pair && ahead.prior_y[KEY_SLOT] && b;
      wire [4*N-1:0] tx=next_tables[4*N*(dst*3)+:4*N];
      wire [4*N-1:0] ty=next_tables[4*N*(dst*3+1)+:4*N];
      wire [4*N-1:0] tz=next_tables[4*N*(dst*3+2)+:4*N];
      always @(posedge clk) begin
        if (produce_base) base[4*N*dst+:4*N] <= raw;
        if (ahead.mark) exact[4*N*dst+:4*N] <= sel_x ? (C ? tz : tx)
                                                           : (sel_y ? ty : base[4*N*dst+:4*N]);
      end
    end
    ca_group4_arith #(.W(W)) datapath(clk,take_cut,exact,entry_hi,future_amount,success,word,next_tables);

  end else begin: bit_path
    reg old_hit0,old_hit1;
    reg [W-1:0] old0,old1;
    reg [W-1:0] x_p,x_g,z_p,z_g,y_amt;
    always @(posedge clk) begin
      if (reset) begin
        old_hit0<=1'b0; old_hit1<=1'b0;
      end else begin
        if (read0.mark) begin
          old_hit0<=end_pair && hit_old(read0.older[1:0]);
          old0<=choose_old(read0.older[0]);
        end
        if (read1.mark) begin
          old_hit1<=tail_phase && read1.older[3] && pending2;
          old1<=pending2_word;
          y_amt<=read1.y;
        end
      end
    end
    wire [W-1:0] r0=old_hit0 ? old0 : ram_q;
    wire [W-1:0] r1=old_hit1 ? old1 : ram_q;
    wire [W-1:0] z_amt=read1.carry ? {W{1'b0}} : read1.z;
    always @(posedge clk) if (read1.mark) begin
      x_p<=~(r0 ^ read1.x); x_g<=read1.x & ~r0;
      z_p<=~(r0 ^ z_amt); z_g<=z_amt & ~r0;
    end
    wire [3*W-1:0] raw_p={z_p,~(r1 ^ y_amt),x_p};
    wire [3*W-1:0] raw_g={z_g, y_amt & ~r1,x_g};
    reg [3*W-1:0] base_p, base_g, new_p, new_g;
    reg [2:0] hit;
    wire [9*W-1:0] next_p,next_g;
    for (genvar dst=0;dst<3;dst=dst+1) begin: target
      localparam integer KEY_SLOT=dst==1 ? 1 : 0;
      wire [1:0] q=ahead.prior[2*KEY_SLOT+:2];
      always @(posedge clk) if (ahead.mark) begin
        base_p[dst*W+:W] <= raw_p[dst*W+:W];
        base_g[dst*W+:W] <= raw_g[dst*W+:W];
        hit[dst] <= end_pair && hit_old(q);
        new_p[dst*W+:W] <= (q[0] && a) ? (C ? next_p[(dst*3+2)*W+:W] : next_p[(dst*3)*W+:W])
                                       : next_p[(dst*3+1)*W+:W];
        new_g[dst*W+:W] <= (q[0] && a) ? (C ? next_g[(dst*3+2)*W+:W] : next_g[(dst*3)*W+:W])
                                       : next_g[(dst*3+1)*W+:W];
      end
    end
    ca_bit5_arith #(.W(W)) datapath(clk,take_cut,base_p,base_g,new_p,new_g,hit,entry_hi,
                                 future_amount,success,word,next_p,next_g);
  end
endmodule
