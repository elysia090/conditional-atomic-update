module tb_pair_residue8;
  parameter integer W=64, A=8, BANK_A=(A<11 ? A : 11),
                    INPUTS=4217, SUPPRESS=1;
  localparam integer L=7, R=(W/8)*9, NB=1<<(A-BANK_A);
  reg clk=0;
  always #5 clk=~clk;
  reg reset=1, slot_valid=0, check_drained=0;
  reg [A-1:0] slot_key=0;
  reg [W-1:0] slot_amount=0;
  wire vs,rs;
  ca_pair_residue8 #(.W(W),.A(A),.BANK_A(BANK_A),.XCOLL(1),.SUPPRESS(SUPPRESS))
    dut(clk,reset,slot_valid,slot_key,slot_amount,vs,rs);

  function automatic [W-1:0] decode(input [R-1:0] raw);
    for (integer g=0;g<W/8;g=g+1)
      decode[8*g+:8]=raw[9*g+:8]-{7'b0,raw[9*g+8]};
  endfunction
  function automatic [W-1:0] seedword(input integer row);
    reg [63:0] r;
    begin
      r=(64'h9e3779b97f4a7c15*64'(row+1))^64'h23dff156e1b48c97;
      seedword=W'(r^(r>>21)^(r<<7));
    end
  endfunction
  function automatic [R-1:0] coded_init(input integer row);
    reg [W-1:0] x;
    reg tag;
    begin
      x=seedword(row);
      for (integer g=0;g<W/8;g=g+1) begin
        // Exercise every wrap case including a nonzero first tag; normal
        // successful writeback always leaves first tag zero.
        tag=((g+row)%2)!=0;
        coded_init[9*g+:9]={tag, (x[8*g+:8]+{7'b0,tag})};
      end
    end
  endfunction

  reg [W-1:0] ref_bank [0:(1<<A)-1];
  reg expected_valid [0:INPUTS+L+8];
  reg expected_bit [0:INPUTS+L+8];
  reg [W-1:0] snap0 [0:INPUTS+L+8];
  reg [W-1:0] snap1 [0:INPUTS+L+8];
  reg [A-1:0] pair0,key;
  integer seed=32'h764b1d29;
  reg [63:0] r;
  integer t,j,checked,snaps,col0,col1,x_read,same_skips;
  wire real_collision=(dut.read0||dut.read1)&&dut.tx_en&&(dut.rd_key==dut.tx_key);
  wire expected_read=(dut.read0||(dut.read1&&!dut.ka.same))&&(!SUPPRESS||!real_collision);

  for (genvar b=0;b<NB;b=b+1) begin: witness_bank
    initial begin
      #1; // after module power-up initialization
      for (integer k=0;k<(1<<BANK_A);k=k+1)
        dut.state_bank.depth[b].part.bank[k]=coded_init((b<<BANK_A)+k);
    end
    always @(posedge check_drained) begin
      for (integer k=0;k<(1<<BANK_A);k=k+1)
        if (decode(dut.state_bank.depth[b].part.bank[k])!==ref_bank[(b<<BANK_A)+k])
          $fatal(1,"drained bank=%0d row=%0d got=%h want=%h",b,k,
                 decode(dut.state_bank.depth[b].part.bank[k]),ref_bank[(b<<BANK_A)+k]);
    end
  end

  always @(posedge clk) if (!reset) begin
    if (dut.bank_collision!==real_collision) $fatal(1,"early equality vs physical mismatch");
    if (dut.physical_rd!==expected_read) $fatal(1,"logical vs physical read mask");
    if (dut.tx_active!==(dut.tx_en ? (NB'(1)<<(dut.tx_key>>BANK_A)):NB'(0)))
      $fatal(1,"write bank decode not exact");
    if (dut.rd_bank!==(NB'(1)<<(dut.rd_key>>BANK_A)))
      $fatal(1,"read bank decode not exact");
    if (dut.read0&&dut.read1) $fatal(1,"two reads");
    if (dut.commit&&dut.tail_phase) $fatal(1,"two results");
    if (dut.duplicate_read1) same_skips=same_skips+1;
    if (real_collision&&dut.read0) col0=col0+1;
    if (real_collision&&dut.read1&&!dut.duplicate_read1) col1=col1+1;
    if (real_collision&&dut.physical_rd) x_read=x_read+1;
  end

  initial begin
    checked=0; snaps=0; col0=0; col1=0; x_read=0; same_skips=0;
    for (j=0;j<(1<<A);j=j+1) ref_bank[j]=seedword(j);
    repeat (3) @(negedge clk);
    reset=0;
    for (t=0;t<INPUTS+L+7;t=t+1) begin
      r={$random(seed),$random(seed)};
      slot_valid=t<INPUTS && ((t<192) || r[7:4]!=4'hf);
      if (t<48) slot_key=((((t/8)%2)^(t%2))!=0) ? (A'(1)<<BANK_A)|A'(1) : A'(2);
      else if (t<88) slot_key=A'(3);
      else if (t<192) slot_key=A'(t%5);
      else slot_key=(t%5==0) ? A'(t%7): A'(r);
      key=slot_valid ? slot_key : '0;
      if ((t%2)==0) begin pair0=key; snap0[t/2]=ref_bank[key]; end
      else snap1[t/2]=(key==pair0) ? snap0[t/2]:ref_bank[key];
      if (t<48) slot_amount=W'(1);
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
      expected_valid[t]=slot_valid;
      expected_bit[t]=slot_valid&&ref_bank[slot_key]>=slot_amount;
      if (expected_bit[t]) ref_bank[slot_key]=ref_bank[slot_key]-slot_amount;
      @(posedge clk);
      #1;
      if (t>=6 && (t%2)==0) begin
        if (decode(dut.exact0)!==snap0[(t-6)/2] || decode(dut.exact1)!==snap1[(t-6)/2])
          $fatal(1,"pair snapshot mismatch at edge %0d",t);
        snaps=snaps+1;
      end
      if (t>=L) begin
        if (vs!==expected_valid[t-L]) $fatal(1,"fixed-latency valid mismatch at edge %0d",t);
        if (expected_valid[t-L]) begin
          if (rs!==expected_bit[t-L]) $fatal(1,"result mismatch at edge %0d",t);
          checked=checked+1;
        end
      end else if (vs!==1'b0) $fatal(1,"early output at edge %0d",t);
      @(negedge clk);
    end
    check_drained=1;
    #1;
    if (col0==0 || col1==0 || same_skips==0)
      $fatal(1,"missing witnesses R0=%0d distinct R1=%0d same-key skip=%0d",col0,col1,same_skips);
    if ((!SUPPRESS && x_read==0) || (SUPPRESS && x_read!=0))
      $fatal(1,"missing or prohibited hostile physical overlap");
    $display("PASS residue8 W=%0d K=%0d banks=%0d L=%0d results=%0d snapshots=%0d R0=%0d R1=%0d X=%0d skipped=%0d suppress=%0d",
             W,1<<A,NB,L,checked,snaps,col0,col1,x_read,same_skips,SUPPRESS);
    $finish;
  end
endmodule

