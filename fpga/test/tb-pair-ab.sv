module tb_pair_ab;
  parameter integer W=64, A=8, PREP=4, CHUNK=W, INPUTS=4217;
  localparam integer L=PREP+3;
  reg clk=0;
  always #5 clk=~clk;
  reg reset=1, slot_valid=0;
  reg [A-1:0] slot_key=0;
  reg [W-1:0] slot_amount=0;
  wire v4,v5,r4,r5;
  ca_pair_ab #(.W(W),.A(A),.PREP(PREP),.CHUNK(CHUNK),.GROUP4(1),.XCOLL(1))
    four(clk,reset,slot_valid,slot_key,slot_amount,v4,r4);
  ca_pair_ab #(.W(W),.A(A),.PREP(PREP),.CHUNK(CHUNK),.GROUP4(0),.XCOLL(1))
    five(clk,reset,slot_valid,slot_key,slot_amount,v5,r5);

  reg [W-1:0] ref_bank [0:(1<<A)-1];
  reg expected_valid [0:INPUTS+L+8];
  reg expected_bit [0:INPUTS+L+8];
  integer seed=32'h764b1d29;
  reg [63:0] r;
  integer t,j,key;
  integer collisions4=0,collisions5=0, checked=0;

  always @(posedge clk) if (!reset) begin
    if (four.read0.mark && four.read1.mark) $fatal(1,"group path read conflict");
    if (five.read0.mark && five.read1.mark) $fatal(1,"bit path read conflict");
    if (four.end_pair && four.tail_phase) $fatal(1,"group path write conflict");
    if (five.end_pair && five.tail_phase) $fatal(1,"bit path write conflict");
    if (four.state_bank.wr_en && four.state_bank.rd_en &&
        four.state_bank.wr_key==four.state_bank.rd_key) collisions4=collisions4+1;
    if (five.state_bank.wr_en && five.state_bank.rd_en &&
        five.state_bank.wr_key==five.state_bank.rd_key) collisions5=collisions5+1;
  end

  initial begin
    for (j=0;j<(1<<A);j=j+1) ref_bank[j]=W'(15+3*j);
    repeat (3) @(negedge clk);
    reset=0;
    for (t=0;t<INPUTS+L+7;t=t+1) begin
      r={$random(seed),$random(seed)};
      slot_valid=t<INPUTS && ((t<100) || r[7:4]!=4'hf);
      if (t<100) key=(t<40) ? 1 : (t%3);
      else key=(t%5==0) ? (t%7) : int'(r[A-1:0]);
      slot_key=A'(key);
      case (t % 11)
      0: slot_amount='0;
      1: slot_amount='1;        // pair sum overflow and impossible joint candidate
      2: slot_amount=ref_bank[slot_key];
      default: slot_amount=W'(r[3:0]);
      endcase
      expected_valid[t]=slot_valid;
      expected_bit[t]=slot_valid && ref_bank[slot_key]>=slot_amount;
      if (expected_bit[t]) ref_bank[slot_key]=ref_bank[slot_key]-slot_amount;
      @(posedge clk);
      #1;
      if (t>=L) begin
        if (v4!==expected_valid[t-L] || v5!==expected_valid[t-L])
          $fatal(1,"valid mismatch at clock %0d: 4=%b 5=%b ref=%b",t,v4,v5,expected_valid[t-L]);
        if (expected_valid[t-L]) begin
          if (r4!==expected_bit[t-L] || r5!==expected_bit[t-L])
            $fatal(1,"result mismatch at clock %0d: 4=%b 5=%b ref=%b",t,r4,r5,expected_bit[t-L]);
          checked=checked+1;
        end
      end else if (v4!==1'b0 || v5!==1'b0) $fatal(1,"early output at clock %0d",t);
      @(negedge clk);
    end
    for (j=0;j<(1<<A);j=j+1)
      if (four.state_bank.bank[j]!==ref_bank[j] || five.state_bank.bank[j]!==ref_bank[j])
        $fatal(1,"drained bank mismatch at row %0d: 4=%h 5=%h ref=%h",
               j,four.state_bank.bank[j],five.state_bank.bank[j],ref_bank[j]);
    if (!(collisions4>0 && collisions5>0)) $fatal(1,"missing same-row collision coverage");
    $display("PASS W=%0d K=%0d P=%0d L=%0d results=%0d collisions 4=%0d 5=%0d",
             W,1<<A,PREP,L,checked,collisions4,collisions5);
    $finish;
  end
endmodule
