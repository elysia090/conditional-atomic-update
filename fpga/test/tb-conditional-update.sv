module tb_optional_debit_ccu;
  parameter integer W=64,A=8,INPUTS=4217,SUPPRESS=1;
  reg clk=0;
  always #5 clk=~clk;
  reg reset=1, slot_valid=0;
  reg [A-1:0] slot_key=0;
  reg [W-1:0] slot_amount=0;
  wire v4,o4;
  ca_optional_debit_ccu #(.W(W),.A(A),.XCOLL(1),.SUPPRESS(SUPPRESS))
    natural(clk,reset,slot_valid,slot_key,slot_amount,v4,o4);
  reg [W-1:0] ref_bank[0:(1<<A)-1];
  reg [W-1:0] prev_balance[0:INPUTS+15];
  reg activity[0:INPUTS+15], success[0:INPUTS+15], positive[0:INPUTS+15];
  integer seed=32'h4e3d09aa, t,j,checked4,samples,collisions,x_reads,zero_skips;
  integer hit1,hit2,hit3, consecutive_latest,run_latest;
  reg [63:0] r;
  function automatic [W-1:0] init_balance(input integer row);
    reg [63:0] v;
    begin
      v=64'h4e63b6a2f5aec871+64'h610c8864680b583b*64'(row);
      init_balance=W'((v^(v<<17))|(64'h1<<((W<=64?W:64)-1)));
    end
  endfunction
  wire real_collision=natural.rd_request&&natural.tx_en&&(natural.rd_key==natural.tx_key);
  wire should_read=natural.rd_request&&(!SUPPRESS||!real_collision);
  always @(posedge clk) if (!reset) begin
    if (natural.latest!==(natural.tx_en&&(natural.key_q[3]==natural.tx_key)))
      $fatal(1,"registered latest guard not aligned");
    if (natural.bank_collision!==real_collision || natural.physical_rd!==should_read)
      $fatal(1,"read mask differs from actual port");
    if (real_collision) collisions=collisions+1;
    if (real_collision&&natural.physical_rd) x_reads=x_reads+1;
    if (natural.valid_q[0]&&!natural.nonzero_q[0]) begin
      if (natural.physical_rd) $fatal(1,"zero debit touched EBR");
      zero_skips=zero_skips+1;
    end
    if (natural.valid_q[1]&&natural.nonzero_q[1]&&natural.r1_new) hit1=hit1+1;
    if (natural.valid_q[2]&&natural.nonzero_q[2]&&natural.r2_new) hit2=hit2+1;
    if (natural.valid_q[3]&&natural.nonzero_q[3]&&natural.latest) begin
      hit3=hit3+1; run_latest=run_latest+1;
      if (run_latest>consecutive_latest) consecutive_latest=run_latest;
    end else run_latest=0;
  end
  initial begin
    checked4=0; samples=0; collisions=0; x_reads=0; zero_skips=0;
    hit1=0;hit2=0;hit3=0;run_latest=0;consecutive_latest=0;
    #1;
    for (j=0;j<(1<<A);j=j+1) begin
      ref_bank[j]=init_balance(j);
      natural.state_bank.bank[j]=ref_bank[j];
    end
    repeat (3) @(negedge clk);
    reset=0;
    for (t=0;t<INPUTS+12;t=t+1) begin
      r={$random(seed),$random(seed)};
      slot_valid=t<INPUTS&&((t<192)||r[7:4]!=4'hf);
      slot_key=t<96 ? A'(1) : (t<192 ? A'(t%5) : (t%7==0 ? A'(t%11) : A'(r)));
      if (t<64) slot_amount=W'(1);
      else case (t%17)
        0: slot_amount='0;
        1: slot_amount='1;
        2: slot_amount=ref_bank[slot_key];
        3: slot_amount=ref_bank[slot_key]+W'(1);
        4: slot_amount=W'(1)<<(W-1);
        5: slot_amount=W'(r);
        6: slot_amount=ref_bank[slot_key]>>1;
        default: slot_amount=W'(r[7:0]);
      endcase
      activity[t]=slot_valid;
      positive[t]=(slot_amount!='0);
      prev_balance[t]=ref_bank[slot_key];
      success[t]=slot_valid&&ref_bank[slot_key]>=slot_amount;
      if (success[t]) ref_bank[slot_key]=ref_bank[slot_key]-slot_amount;
      @(posedge clk);
      if (t>=4&&activity[t-4]&&positive[t-4]) begin
        if (natural.sword!==prev_balance[t-4])
          $fatal(1,"missing preceding logical state at %0d: %h want %h",t,
                 natural.sword,prev_balance[t-4]);
        samples=samples+1;
      end
      #1;
      if (t>=4) begin
        if (v4!==activity[t-4] || o4!==success[t-4]) $fatal(1,"natural result/age %0d",t);
        if (v4) checked4=checked4+1;
      end else if (v4!==1'b0) $fatal(1,"natural early result %0d",t);
      @(negedge clk);
    end
    for (j=0;j<(1<<A);j=j+1)
      if (natural.state_bank.bank[j]!==ref_bank[j])
        $fatal(1,"drained bank row=%0d",j);
    if (collisions==0 || zero_skips==0 ||
        hit1==0 || hit2==0 || hit3==0 || consecutive_latest<40)
      $fatal(1,"insufficient timed/collision/skip/age/continuous same-key coverage");
    if ((SUPPRESS&&x_reads!=0) || (!SUPPRESS&&x_reads==0))
      $fatal(1,"hostile-operation count inconsistent with suppression");
    $display("PASS optional CCU2C W=%0d K=%0d L4=%0d snapshots=%0d X=%0d potential=%0d zero-skip=%0d older/new=%0d/%0d/%0d chain=%0d",
             W,1<<A,checked4,samples,x_reads,collisions,zero_skips,hit1,hit2,hit3,consecutive_latest);
    $finish;
  end
endmodule
