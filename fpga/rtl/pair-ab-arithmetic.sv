// Arithmetic blocks for the matched two-request experiments.
// Bit ordering: lane 0=X, 1=Y, 2=Z; groups LSB first.
// Independent early table helper and data/guard arithmetic only.
// The synchronous one-bank/forwarding wrapper supplies phase and raw records.
module ca_prefix_span #(
  parameter integer N=64, L=0, H=$clog2(N)
) (
  input  wire [N-1:0] g_in, p_in,
  output wire [N-1:0] g_out, p_out
);
  wire [N-1:0] g [L:H], p [L:H];
  assign g[L] = g_in;
  assign p[L] = p_in;
  for (genvar level=L; level<H; level=level+1) begin: level_combine
    localparam integer DIST = 1 << level;
    for (genvar i=0; i<N; i=i+1) begin: bit_combine
      if (i < DIST) begin: carry_through
        assign g[level+1][i] = g[level][i];
        assign p[level+1][i] = p[level][i];
      end else begin: combine
        assign g[level+1][i] = g[level][i] | (p[level][i] & g[level][i-DIST]);
        assign p[level+1][i] = p[level][i] & p[level][i-DIST];
      end
    end
  end
  assign g_out = g[H];
  assign p_out = p[H];
endmodule

// A compiled T(s,d)=(D0_hi,D0_lo,G,P).  D1=(D0-1) mod 4.
module ca_pair_table2(
  input  wire [1:0] state_bits, amount_bits,
  output wire [3:0] table_bits
);
  wire [1:0] q = state_bits ^ amount_bits;
  wire [1:0] p = ~q;
  wire [1:0] g = amount_bits & ~state_bits;
  assign table_bits = {q[1]^g[0], q[0], g[1] | (p[1]&g[0]), &p};
endmodule

// 4-input functions of (next_amount_hi, next_amount_lo, D0_hi, D0_lo).
// Do not insert a D1 decode on the speculative table path.
module ca_pair_transfer4(
  input  wire [1:0] difference0, next_amount,
  output wire [3:0] borrow0_table, borrow1_table
);
  localparam [15:0] P0 = 16'h8421, G0 = 16'h7310, L0 = 16'h5a5a, H0 = 16'h639c;
  localparam [15:0] P1 = 16'h1842, G1 = 16'he620, L1 = 16'ha5a5, H1 = 16'hc639;
  wire [3:0] index = {next_amount, difference0};
  assign borrow0_table = {H0[index], L0[index], G0[index], P0[index]};
  assign borrow1_table = {H1[index], L1[index], G1[index], P1[index]};
endmodule

module ca_group4_arith #(
  parameter integer W=64,
  parameter integer N=(W+1)/2,
  parameter integer H=$clog2(N),
  parameter integer J=H<4 ? H : 4
) (
  input  wire clk, cut_enable,
  input  wire [12*N-1:0] exact_tables,
  input  wire [2:0] entry_impossible,
  input  wire [3*W-1:0] next_amount,
  output wire [2:0] success,
  output wire [3*W-1:0] result_words,
  output wire [36*N-1:0] next_tables
);
  // No speculative next-table bits in this register.
  for (genvar src=0; src<3; src=src+1) begin: source_lane
    wire [N-1:0] g0,p0,gA,pA,gB,pB;
    reg [N-1:0] g_cut,p_cut;
    reg [2*N-1:0] d_cut;
    reg hi_cut;
    wire [2*N-1:0] candidate;
    for (genvar i=0; i<N; i=i+1) begin: take_leaf
      assign p0[i] = exact_tables[4*(src*N+i)];
      assign g0[i] = exact_tables[4*(src*N+i)+1];
      always @(posedge clk) if (cut_enable)
        d_cut[2*i+:2] <= exact_tables[4*(src*N+i)+2+:2];
    end
    ca_prefix_span #(.N(N),.L(0),.H(J)) stage_a(g0,p0,gA,pA);
    always @(posedge clk) if (cut_enable) begin
      g_cut <= gA;
      p_cut <= pA;
      hi_cut <= entry_impossible[src];
    end
    ca_prefix_span #(.N(N),.L(J),.H(H)) stage_b(g_cut,p_cut,gB,pB);
    assign success[src] = !(hi_cut | gB[N-1]);
    for (genvar i=0; i<N; i=i+1) begin: finish_group
      wire beta;
      if (i==0) assign beta = 1'b0;
      else assign beta = gB[i-1];
      wire [1:0] d0 = d_cut[2*i+:2];
      wire [1:0] d1 = {~(d0[1]^d0[0]), ~d0[0]};
      assign candidate[2*i+:2] = beta ? d1 : d0;
      for (genvar dst=0; dst<3; dst=dst+1) begin: local_transfer
        wire [2*N-1:0] padded_dst = {{(2*N-W){1'b0}}, next_amount[dst*W+:W]};
        wire [3:0] t0,t1;
        ca_pair_transfer4 lookup(d0,padded_dst[2*i+:2],t0,t1);
        assign next_tables[4*((dst*3+src)*N+i)+:4] = beta ? t1 : t0;
      end
    end
    assign result_words[src*W+:W] = candidate[W-1:0];
  end
endmodule

module ca_bit5_arith #(
  parameter integer W=64,
  parameter integer H=$clog2(W),
  parameter integer J=H<4 ? H : 4
) (
  input  wire clk, cut_enable,
  input  wire [3*W-1:0] base_p, base_g, forwarded_p, forwarded_g,
  input  wire [2:0] forwarded_hit, entry_impossible,
  input  wire [3*W-1:0] next_amount,
  output wire [2:0] success,
  output wire [3*W-1:0] result_words,
  output wire [9*W-1:0] next_p, next_g
);
  for (genvar src=0; src<3; src=src+1) begin: source_lane
    wire [W-1:0] g0,p0,gA,pA,gB,pB;
    reg [W-1:0] g_cut,p_cut,local_p;
    reg hi_cut;
    assign g0 = forwarded_hit[src] ? forwarded_g[src*W+:W] : base_g[src*W+:W];
    assign p0 = forwarded_hit[src] ? forwarded_p[src*W+:W] : base_p[src*W+:W];
    ca_prefix_span #(.N(W),.L(0),.H(J)) stage_a(g0,p0,gA,pA);
    always @(posedge clk) if (cut_enable) begin
      g_cut <= gA;
      p_cut <= pA;
      local_p <= p0;
      hi_cut <= entry_impossible[src];
    end
    ca_prefix_span #(.N(W),.L(J),.H(H)) stage_b(g_cut,p_cut,gB,pB);
    wire [W-1:0] beta = gB << 1;
    wire [W-1:0] d_word = ~(local_p ^ beta);
    assign result_words[src*W+:W] = d_word;
    assign success[src] = !(hi_cut | gB[W-1]);
    for (genvar dst=0; dst<3; dst=dst+1) begin: local_transfer
      wire [W-1:0] t = next_amount[dst*W+:W];
      // Exact fused field functions; synthesis is free to pack them into LUTs.
      assign next_p[(dst*3+src)*W+:W] = (local_p ^ t) ^ beta;
      assign next_g[(dst*3+src)*W+:W] = t & (local_p ^ beta);
    end
  end
endmodule
