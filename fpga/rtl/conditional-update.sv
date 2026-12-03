module ca_ce13 #(parameter integer A=13)(input wire [A-1:0]key,previous,
 input wire okay,read_valid,reset,output wire ce);
 wire [12:0] a={{(13-A){1'b0}},key}, b={{(13-A){1'b0}},previous};
 wire [4:0] match; assign match[0]=1'b1;
 // Each half absorbs a failed pair equality into zero, otherwise preserving the incoming carry.
 // Failure cannot recover. The six two-bit pairs use only the fast neighbor carry edges.
 for(genvar j=0;j<3;j=j+1)begin:pair
   CCU2C #(.INIT0(16'h9009),.INIT1(16'h9009),.INJECT1_0("YES"),.INJECT1_1("YES")) gate(
     .A0(a[4*j]),.B0(b[4*j]),.C0(a[4*j+1]),.D0(b[4*j+1]),
     .A1(a[4*j+2]),.B1(b[4*j+2]),.C1(a[4*j+3]),.D1(b[4*j+3]),
     .CIN(match[j]),.COUT(match[j+1]));
 end
 wire ready=read_valid&&!reset;
 // Accepted zero also publishes the precise unchanged state. Suppress its read when matching;
 // a physical write still separately requires a nonzero debit.
 CCU2C #(.INIT0(16'h9090),.INIT1(16'hf00f),.INJECT1_0("YES"),.INJECT1_1("NO")) top(
    .A0(a[12]),.B0(b[12]),.C0(okay),.D0(1'b0),
    .A1(1'b1),.B1(1'b0),.C1(ready),.D1(1'b1),.CIN(match[3]),.COUT(match[4]));
 // FCO above = !ready || (okay && key==previous), invert in the same physical chain.
 CCU2C #(.INIT0(16'hffff),.INIT1(16'h0000),.INJECT1_0("NO"),.INJECT1_1("NO")) out(
    .A0(1'b0),.B0(1'b0),.C0(1'b0),.D0(1'b0),
    .A1(1'b0),.B1(1'b0),.C1(1'b0),.D1(1'b0),.CIN(match[4]),.S0(ce));
endmodule



module ca_sum2_select #(parameter W=8, localparam N=(W+1)/2, P=N*2)(
 input wire [W-1:0] h,a,b, input wire choose,output wire [W-1:0] d,output wire co);
 wire [P-1:0] hh={{(P-W){1'b0}},h}, aa={{(P-W){1'b0}},a}, bb={{(P-W){1'b0}},b};wire [P-1:0] ss;
 wire [N:0] c;assign c[0]=0;
 for(genvar i=0;i<N;i=i+1)begin:pair
 CCU2C #(.INIT0(16'h665a),.INIT1(16'h665a),.INJECT1_0("NO"),.INJECT1_1("NO")) gate(
 .A0(hh[2*i]),.B0(bb[2*i]),.C0(aa[2*i]),.D0(choose),
 .A1(hh[2*i+1]),.B1(bb[2*i+1]),.C1(aa[2*i+1]),.D1(choose),
 .CIN(c[i]),.S0(ss[2*i]),.S1(ss[2*i+1]),.COUT(c[i+1]));
 end
 assign d=ss[W-1:0];
 if(W%2)assign co=ss[W];else assign co=c[N];
endmodule

module home_ram #(parameter W=64,A=11,HOME=0,INIT_BASE=15,XCOLL=0)
(input wire clk,rd,wr,input wire [A-1:0] rk,wk,input wire [W-1:0] wd,output reg[W-1:0] q);
 (* ram_style="block", no_rw_check *) reg[W-1:0] mem[0:(1<<A)-1];
 reg[W-1:0] sampled;
 `ifdef CA_INIT_MEM
 initial $readmemh("init.mem",mem,0,(1<<A)-1);
 `else
 initial for(integer i=0;i<(1<<A);i=i+1)mem[i]=~W'(INIT_BASE+3*((HOME<<A)+i));
 `endif
 always @(posedge clk)begin
  if(wr)mem[wk]<=wd;
  if(rd)sampled<=XCOLL&&wr&&(rk==wk)?{W{1'bx}}:mem[rk];
  q<=sampled;
 end
endmodule

module ca_home #(parameter W=64,A=11,HOME=0,INIT_BASE=15,XCOLL=0,SUPPRESS=1)
(input wire clk,reset,req,input wire[A-1:0] k,input wire[W-1:0] x,output wire acceptance,
 output wire wr_emit,rd_emit,output wire[A-1:0] write_key,output wire[W-1:0] write_data);
 reg v0,v1,eq1,eq1q,eq2,col0,hasold,nz0,nz1;
 reg[A-1:0] k0,k1,k2;
 reg[W-1:0] x0,x1;
 wire dirty;reg qualnz;wire answer;
 assign dirty=answer&&qualnz;assign acceptance=answer;
 wire[W-1:0] latest;reg[W-1:0] saved0,older;
 assign wr_emit=!reset&&dirty;
 assign write_key=k2;assign write_data=latest;
 wire col=req&&wr_emit&&(k==k2);
 `ifdef CA_POISON_ORACLE
 if (SUPPRESS) begin:ctl
 `else
 if (1'b1) begin:ctl
 `endif
   ca_ce13 #(.A(A)) gate(k,k2,answer,req,reset,rd_emit);
 end
 `ifdef CA_POISON_ORACLE
 else assign rd_emit=!reset&&req;
 `endif
 wire[W-1:0] raw;
 home_ram #(.W(W),.A(A),.HOME(HOME),.INIT_BASE(INIT_BASE),.XCOLL(XCOLL)) store(clk,rd_emit,wr_emit,k,k2,latest,raw);
 always @(posedge clk)begin
  if(reset)begin v0<=0;v1<=0;col0<=0;hasold<=0;end else
   begin v0<=req;v1<=v0;col0<=
 `ifdef CA_POISON_ORACLE
     SUPPRESS ? !rd_emit : col;
 `else
     !rd_emit;
 `endif
 hasold<=col0||(eq2&&answer);end
  k0<=k;k1<=k0;k2<=k1;
  x0<=x;x1<=x0;
  nz0<=|x;nz1<=nz0;
  saved0<=latest;
  older<=(eq2&&answer)?latest:saved0;
  eq1<=req&&v0&&(k==k0);eq1q<=eq1;eq2<=req&&v1&&(k==k1);
 end
 // Resolve cold/older in the native carry cell while latest is evaluated independently.
 // The immediately preceding decision gates only the final one-bit/bus selection, not a carry input.
 wire hot=eq1q&&answer;wire[W-1:0] hc,hp;wire bc,bp;
 ca_sum2_select #(.W(W)) cold(x1,raw,older,hasold,hc,bc);
 // Independent latest lane: H+x. The special tail is adjacent to the carry output in both lanes.
 ca_sum2_select #(.W(W)) prev(x1,latest,{W{1'b0}},1'b0,hp,bp);
 wire active=v1&&!reset;wire [1:0] branch_ok;
 for(genvar l=0;l<2;l=l+1)begin:tail
   // Lower half: pass active ? overflow : 1. Upper S1 inverts this to a qualified acceptance.
   CCU2C #(.INIT0(16'hf00f),.INIT1(16'hffff),.INJECT1_0("NO"),.INJECT1_1("NO")) gate(
    .CIN(l==0?bc:bp),.A0(1'b1),.B0(1'b0),.C0(active),.D0(1'b1),
    .A1(1'b0),.B1(1'b0),.C1(1'b0),.D1(1'b0),.S1(branch_ok[l]));
 end
 // LSR uses the already-required early forwarding tag, never a carry-dependent veto:
 // the physical register DI is the cold result, M is the latest result.
 TRELLIS_FF #(.CEMUX("1"),.GSR("DISABLED"),.REGSET("RESET"),.LSRMODE("PRLD"),.SRMODE("LSR_OVER_CE"))
   answerq(.CLK(clk),.DI(branch_ok[0]),.M(branch_ok[1]),.LSR(hot),.CE(1'b1),.Q(answer));
 // ECP5 synchronous parallel preload. DD input has its own local CCU sum; M is the other hot sum.
 for(genvar j=0;j<W;j=j+1)begin:ret
  TRELLIS_FF #(.CEMUX("1"),.GSR("DISABLED"),.REGSET("RESET"),.LSRMODE("PRLD"),.SRMODE("LSR_OVER_CE"))
   stateq(.CLK(clk),.DI(hc[j]),.M(hp[j]),.LSR(hot),.CE(1'b1),.Q(latest[j]));
 end
 always @(posedge clk)qualnz<=nz1;
endmodule

module ca_conditional_update_l2 #(parameter W=64,A=13,INIT_BASE=15,XCOLL=0,SUPPRESS=1,
 localparam L=0,H=1,D=A)
(input wire clk,reset,slot_valid,input wire[A-1:0] slot_key,input wire[W-1:0]slot_amount,output reg result_valid, output wire result);
 wire [H-1:0] accept,wr,rd;wire[D-1:0] wk[H];wire[W-1:0] wd[H];
 for(genvar j=0;j<H;j=j+1)begin:b
    wire mine=slot_valid&&((slot_key>>D)==j);
    ca_home #(.W(W),.A(D),.HOME(j),.INIT_BASE(INIT_BASE),.XCOLL(XCOLL),.SUPPRESS(SUPPRESS))
       unit(clk,reset,mine,slot_key[D-1:0],slot_amount,accept[j],wr[j],rd[j],wk[j],wd[j]);
 end
 assign result= |accept;
 reg v0,v1;
 always @(posedge clk)begin
  if(reset)begin v0<=0;v1<=0;end else begin v0<=slot_valid;v1<=v0;end
  result_valid<=!reset&&v1;

 end
 `ifndef SYNTHESIS
 wire physical_wr=|wr,physical_rd=|rd; wire[A-1:0] rd_key=slot_key;
 reg[A-1:0] tx_key;reg[W-1:0]tx_data;always @*begin
 tx_key='0;tx_data='0;for(integer i=0;i<H;i=i+1)if(wr[i])begin tx_key=(i<<D)|wk[i];tx_data=wd[i];end end
 always @(posedge clk)if(!reset)begin
   if ((wr&(wr-1))!=0 || (rd&(rd-1))!=0) $fatal(1,"multi-bank rd/wr");
   for(integer j=0;j<H;j=j+1)if(rd[j]&&wr[j]&&wk[j]==slot_key[D-1:0]&&SUPPRESS)$fatal(1,"illegal bank coll");
 end
 task automatic poke(input[A-1:0] k,input[W-1:0] value);b[0].unit.store.mem[k]=value;endtask
 function automatic[W-1:0] peek(input[A-1:0] k);peek=b[0].unit.store.mem[k];endfunction
 function automatic[W-1:0] sample(input[A-1:0] k);sample=b[0].unit.store.sampled;endfunction
 `endif
endmodule
