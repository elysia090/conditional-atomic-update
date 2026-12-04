`timescale 1ns/1ps

// End-to-end cycle/oracle test, with a second deliberately hostile RAM model.
// SUPPRESS=0 is a simulation-only control, not a physical EBR configuration.
module tb_conditional_update_l2;
  parameter integer W=64,A=13,STEPS=20000;
  localparam integer N=1<<A, M=STEPS+1024;
  reg clk=0, reset=1, slot_valid=0;
  always #5 clk=~clk;
  reg [A-1:0] slot_key=0;
  reg [W-1:0] slot_amount=0;
  wire rv_safe, r_safe, rv_poison, r_poison;
  ca_conditional_update_l2 #(.W(W),.A(A),.XCOLL(1),.SUPPRESS(1)) safe_dut(
    clk,reset,slot_valid,slot_key,slot_amount,rv_safe,r_safe
  );
  ca_conditional_update_l2 #(.W(W),.A(A),.XCOLL(1),.SUPPRESS(0)) poison_dut(
    clk,reset,slot_valid,slot_key,slot_amount,rv_poison,r_poison
  );

  reg [W-1:0] oracle[0:N-1];
`ifdef CA_HARDCAML_TRACE
  wire [64:0] oracle_sum;
  forwarded_sum reference_step(
    .raw(~oracle[slot_key]),.older(64'b0),.prior(64'b0),
    .amount(slot_amount),.have(1'b0),.hot(1'b0),.sum(oracle_sum)
  );
`endif
  reg [W-1:0] expected_data[0:M-1];
  reg [A-1:0] expected_key[0:M-1];
  bit expected_valid[0:M-1], expected_ok[0:M-1], expected_write[0:M-1], expected_zero[0:M-1];
  integer i=0, n_valid=0, n_accept=0, n_reject=0, n_write=0, n_collision=0;
  integer n_adj_dirty=0, n_adj_reject=0, n_zero=0;
  integer n_zero_snapshot=0; integer n_read=0, n_zero_read=0, n_zero_write=0;
  reg [63:0] rng=64'h8eeb4266522ea962;

  function automatic [63:0] next_rng(input [63:0] v);
    reg [63:0] y;
    begin
      y=v^(v<<13); y=y^(y>>7); next_rng=y^(y<<17);
    end
  endfunction

  task automatic cycle(input bit v, input [A-1:0] k, input [W-1:0] x);
    bit write_en, collision, snap_zero, read_en, want_valid, want_ok;
    reg [W-1:0] before_row;
    begin
      @(negedge clk);
      slot_valid=v; slot_key=k; slot_amount=x;
      before_row=oracle[k];
      expected_key[i]=k; expected_valid[i]=v; expected_zero[i]=x==0;
`ifdef CA_HARDCAML_TRACE
      // Validate the generated step against unsigned sequential arithmetic,
      // then use it for the unchanged timed response/write/drain monitors.
      #1;
      if (oracle_sum[64] !== (before_row<x) || ~oracle_sum[63:0] !== (before_row-x))
        $fatal(1,"Hardcaml reference differs at slot %0d",i);
      expected_ok[i]=v&&!oracle_sum[64];
      expected_data[i]=~oracle_sum[63:0];
`else
      expected_ok[i]=v&&(before_row>=x);
      expected_data[i]=before_row-x;
`endif
      expected_write[i]=expected_ok[i]&&(x!=0);
      if (expected_write[i]) oracle[k]=expected_data[i];
      if (v) begin
        n_valid=n_valid+1;
        if (x==0) n_zero=n_zero+1;
        if (expected_ok[i]) n_accept=n_accept+1;
        else n_reject=n_reject+1;
        if (i>0&&expected_valid[i-1]&&expected_key[i-1]==k) begin
          if (expected_write[i-1]) n_adj_dirty=n_adj_dirty+1;
          else if (!expected_ok[i-1]) n_adj_reject=n_adj_reject+1;
        end
      end

      // These monitors run before the NBA updates on the read/write edge.
      @(posedge clk);
      write_en=i>=3&&expected_write[i-3];
      if (safe_dut.physical_wr!==write_en||poison_dut.physical_wr!==write_en)
        $fatal(1,"i=%0d wrong write enable expected=%b got=%b/%b",
               i,write_en,safe_dut.physical_wr,poison_dut.physical_wr);
      collision=0;
      if (write_en) begin
        n_write=n_write+1;
        if (expected_zero[i-3]) n_zero_write=n_zero_write+1;
        if (safe_dut.tx_key!==expected_key[i-3]||poison_dut.tx_key!==expected_key[i-3]
            ||safe_dut.tx_data!==~expected_data[i-3]||poison_dut.tx_data!==~expected_data[i-3])
          $fatal(1,"i=%0d wrong physical write expected=%0h:%0h",i,expected_key[i-3],~expected_data[i-3]);
        collision=v&&k==expected_key[i-3];
      end
      snap_zero=i>=3 && expected_ok[i-3] && expected_zero[i-3] && k==expected_key[i-3];
      if(v&&snap_zero)n_zero_snapshot=n_zero_snapshot+1;
      read_en=v;
      if (read_en&&!collision&&!snap_zero) begin
        n_read=n_read+1;
        if (x==0) n_zero_read=n_zero_read+1;
      end
      if (safe_dut.physical_rd!==(read_en&&!collision&&!snap_zero)||poison_dut.physical_rd!==read_en)
        $fatal(1,"i=%0d wrong read enables (expected read %b, collision %b)",i,read_en,collision);
      if (read_en&&(safe_dut.rd_key!==k||poison_dut.rd_key!==k))
        $fatal(1,"i=%0d wrong read key",i);
      if (collision) n_collision=n_collision+1;

      #1;  // Result and sampled row after the NBA updates of this same edge.
      if (collision&&poison_dut.sample(k)!=={W{1'bx}})
        $fatal(1,"i=%0d the deliberately hostile read did not poison sampled",i);
      want_valid=i>=2&&expected_valid[i-2];
      want_ok=want_valid&&expected_ok[i-2];
      if (rv_safe!==want_valid||rv_poison!==want_valid||r_safe!==want_ok||r_poison!==want_ok)
        $fatal(1,"i=%0d misaligned or wrong result expected=%b:%b got=%b:%b / %b:%b",
               i,want_valid,want_ok,rv_safe,r_safe,rv_poison,r_poison);
      i=i+1;
    end
  endtask

  reg [A-1:0] k;
  reg [W-1:0] x;
  initial begin
    #1;  // Replace the default RAM image after its initial block.
    for (integer j=0;j<N;j=j+1) begin
      rng=next_rng(rng);
      oracle[j]=W'(rng);
    end
    oracle[0]='0; oracle[1]='1; oracle[2]='1; oracle[3]='0; oracle[4]='1;
    oracle[5]=W'(2); oracle[6]='1; oracle[7]=W'(1)<<(W-1);
    for (integer j=0;j<N;j=j+1) begin
      safe_dut.poke(j,~oracle[j]);
      poison_dut.poke(j,~oracle[j]);
    end
    repeat (2) @(posedge clk);
    #1 reset=0;

    cycle(1,0,'0); cycle(1,0,W'(1)); cycle(1,1,'1); cycle(1,1,W'(1));
    cycle(1,1,'0); cycle(1,0,'1); cycle(1,7,oracle[7]-1'b1);
    cycle(1,7,W'(2)); cycle(1,7,W'(1)); cycle(1,7,W'(1));
    // Read/write same-address overlap precisely three clocks after admission.
    for (integer j=0;j<12;j=j+1) begin
      cycle(1,4,W'(1)); cycle(1,3,'0); cycle(0,4,'1); cycle(1,0,'1);
    end
    cycle(1,4,W'(1));
    // Adjacent same-key writes, intervening failures, and nonlocal aliases.
    for (integer j=0;j<64;j=j+1) begin
      cycle(1,2,W'(1)); cycle(1,2,'1); cycle(1,2,'0); cycle(1,2,W'(1));
    end
    cycle(1,5,W'(2)); cycle(1,6,W'(3)); cycle(1,5,W'(1)); cycle(1,6,W'(4));
    cycle(1,6,oracle[6]); cycle(1,6,W'(1)); cycle(0,5,'0); cycle(1,6,'0);

    for (integer j=0;j<STEPS;j=j+1) begin
      rng=next_rng(rng);
      case (j%8)
        0,1: k=A'(rng&7);
        2: k=A'(rng);
        3,4: k=expected_key[i-1];
        5: k=expected_key[i-4];
        6: k=expected_key[i-2];
        7: k=expected_key[i-3];
      endcase
      rng=next_rng(rng);
      case (j%11)
        0: x='0;
        1: x=W'(1);
        2: x='1;
        3: x=oracle[k];
        4: x=oracle[k]+W'(1);
        5: x=oracle[k]>>1;
        6: x=oracle[k]>>2;
        7: x=(oracle[k]>>3)+W'(1);
        default: x=W'(rng);
      endcase
      cycle(j%31!=30,k,x);
    end
    repeat (9) cycle(0,'0,'0);
    for (integer j=0;j<N;j=j+1) begin
      if (safe_dut.peek(j)!==~oracle[j]||poison_dut.peek(j)!==~oracle[j])
        $fatal(1,"drained state mismatch key=%0d expected=%0h",j,oracle[j]);
    end
    if (!(n_collision>=12&&n_adj_dirty>0&&n_adj_reject>0&&n_zero>0&&n_accept>0&&n_reject>0&&n_write>0))
      $fatal(1,"incomplete directed/random coverage");
    if (n_zero_read==0||n_zero_write!=0)
      $fatal(1,"incomplete zero activity check");
    if(n_zero_snapshot==0)$fatal(1,"missing zero snapshot cases");
`ifdef CA_HARDCAML_TRACE
    $display("PASS Hardcaml sequential step checked on all %0d slots",i);
`endif
    $display("Independent age-three accepted-zero key matches avoiding reads=%0d",n_zero_snapshot);
    $display("PASS W=%0d A=%0d slots=%0d valid=%0d accept=%0d reject=%0d reads=%0d writes=%0d collisions=%0d adj_dirty=%0d adj_reject=%0d zero=%0d zero_reads=%0d zero_writes=%0d rows=%0d",
             W,A,i,n_valid,n_accept,n_reject,n_read,n_write,n_collision,n_adj_dirty,n_adj_reject,n_zero,n_zero_read,n_zero_write,N);
    $finish;
  end
endmodule

