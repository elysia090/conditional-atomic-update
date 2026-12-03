# Conditional debits in a banked residue machine

## Contract and envelope

One slot is accepted on every clock, with independent validity. For a valid slot `(k,x)`, return `s[k] >= x`, and replace `s[k]` with `s[k]-x` precisely when accepted. Observations are ordered results and final/quiescent state; a simultaneous asynchronous intermediate read is not part of the contract. The refinement argument begins with any defined logical bank. The FPGA build currently initializes to `INIT_BASE + 3*key` modulo the state width; it does not yet expose a general initialization-image interface. The simulation injects independent high-bit states and different encodings. Reset is startup or quiescent, not an abort of already accepted requests.

In the physical candidate W=64, K=8192, one synchronous shared logical 1R1W bank (one read and one write at most per edge), 7-edge result latency, one slot per edge. The 250 MHz objective is 4 ns per edge, 28 ns from each slot to its result, and 250M slots/s if achieved. Failed/zero updates need no physical write. Two same-key slots need no second physical read after the first has supplied that row. No data-path fallback or alternate executable design is needed.

## The local lemma (total, not just reachable)

Let B=256. A stripe is `(d,u)` with d in 0..255 and u in {0,1}; decode it as `s=(d-u) mod B`. For new amount stripe t let `h=d-t-u` and `d'=h mod B` (nonnegative residue). Then

- `d'=(s-t) mod B`;
- `G=[s<t]=[h<0] AND NOT [u=1 AND d=0]`;
- `P=[s=t]=[d'=0]`.

The first identity follows because s changes d-u only by a multiple of B. If u=1,d=0, then s=B-1, so G=0 for every t; otherwise s=d-u exactly and G=[h<0]. Residue zero means two canonical digits in the same B-element interval are equal. Thus G/P are disjoint without relying on initialized or reachable tag patterns. This includes the first stripe's unexpected input tag. The outgoing first tag is always zero.

The native strip calculation is the single unsigned widened addition `{0,d,1}+{0,~t,~u}`. The synthetic bottom carry is 1-u, so its data bits are precisely d' and inverted top carry is [h<0]. It is intended to infer ECP5 CCU2C, which must be checked in the mapped design. G needs one local wrap test; P is only a strip-zero test, not word-wide normalization.

For an incoming subtraction borrow b, the next borrow is `G OR (P AND b)` and the outgoing residue/tag packet is `(d',b)`. Ripple from low to high: with true global borrow b_i and local signed difference s_i-t_i, `s_i-t_i-b_i = (d_i'-b_i) mod B - B*b_(i+1)`; summing weighted by B^i cancels internal borrows. The decoded packet is exactly the word's modular difference and the final borrow decides unsigned success. In parallel, setting carry operands `A_i=G_i`, `Z_i=G_i OR P_i` gives the same recurrence because their XOR is P_i and their AND is G_i. The carry into stripe i is thus `sum_i XOR P_i`; final carry-out is the final borrow. At i=0 the incoming is fixed zero, so P_0 is unnecessary. This is a short inter-stripe native carry, not a prefix over full-width future leaves.

A transfer-only local summary has three possibilities (constant 0, identity, constant 1), so two bits are necessary and sufficient in an opaque fixed-length code. If emitting the result and transfer, the exact semantic class is signed delta=s-t, one of 2B-1 possibilities. At incoming 0, (d',G) recovers delta, and any two different deltas differ on this observation. It is therefore exactly 9 bits at B=256; P is redundant. Registering it off the inter-stripe carry is a physical choice, not an information claim.

## What borrow storage is actually necessary

If the feedback format must keep the unmodified d' vector, drops the old operands and transfer flags, and must decode a result immediately, the N-1 inter-stripe input borrows are sufficient and necessary in the worst case. Sufficiency is local decoding, with b_0=0. For necessity, keep every d'_i=1. Independently for each non-final stripe choose (s_i,t_i)=(1,0), yielding kill, or (0,B-1), yielding generate. Both have d'_i=1. Choose kill at the top; all patterns accept. Each independently chosen carry into the following stripe changes its decoded digit between 1 and 0. With the unchanged d' vector there are 2^(N-1) distinct results, so fewer metadata bits identify at least two results incorrectly. For W64 there are 7 bits in this cut and the physical 72-bit shape has one padding bit. This is not a lower bound on alternate encodings: a decoded canonical word uses 64 bits. Keeping the old P/G vectors can reconstruct the tags, but preserves more metadata and moves the prefix computation across the cut; it does not eliminate the information. FPGA LUT, placement and Fmax lower bounds do not follow.

## Paired composition

Let the pair use x then y, initial relevant words s0,s1. Set a=[s0>=x], b=[s1>=y], c=[s0>=x+y] with a true W+1-bit sum (overflow rejects c). If keys differ, the answers are a,b and independent selected packets X,Y. If keys are equal, s1=s0, the answers are a and `c OR (b AND NOT a)`. Result packet is Z when c, else X when a, else Y when b, else no change. Indeed if both succeed they debit x+y; if x succeeds, then y is admissible iff the joint amount fits; if x fails, y sees the original balance. Each selected packet from the local lemma decodes to the required final word. Positive written amounts change a value; zero or failed debits do not require a physical write. When both records are present they concern different keys.

For positive 0<y<x and representable x+y, the second result has all three transition boundaries y,x,x+y. In a basis using only parallel single-boundary predicates [s>=T] followed by Boolean logic, each boundary must occur in the basis (move across it with every other predicate constant). Thus three are necessary and sufficient there. This says nothing about the minimum number of bit gates or full candidate words. When x<=y, the y-only interval is empty; overflow excludes the joint branch. With no known value in the overlay, each distinct positive key needs one observation: compare the same request on states 0 and its amount. One read of a same-key pair suffices; already known complete row values, zero-only keys, and often failed changes reduce actual traffic. The HDL removes the duplicate same-key read; it does not claim optimal traffic for zero-only or forwarded rows.

## Physical versions, collisions and clocks

Write records have definite order: logical pair number, then lane0/1 within a pair. Disabled records are harmless. Let S_i be the reference state before pair i. A physical snapshot is a prefix of this write order. To obtain a newer target prefix, take the latest matching record in the missing suffix, if any; otherwise use the raw row. Any same-edge write which can corrupt the read data is itself in this missing suffix. This shows correctness even when a colliding read returns an arbitrary entire word, and supports suppressing it. The same lemma applies to representative packets: select the complete packet, never combine fields from different versions. Its decode is the selected logical value.

Let F_i=2i+1 be the pair collection edge, E_i=F_i+4, C_i=F_i+6. At C_i the two output commit records are registered; physical W_i0 is sampled at C_i+1, physical W_i1 at C_i+2. Simultaneous arrival of next records does not change the captured physical port record (pre-edge value). There is at most one write on each edge.

Read0 at F_i uses the address accepted at F_i-1. F_i=C_(i-3). Physically W_(i-4)0 has landed; W_(i-4)1 can collide. Save the latest match from W_(i-4)1 and both newly committed (i-3) records. It repairs the OUTREG output at F_i+1 to S_(i-2). Read1 at F_i+1 uses the second address accepted at F_i. Physically the (i-4) pair has drained; W_(i-3)0 can collide. Either matching record of (i-3) repairs its OUTREG output at F_i+2 to S_(i-2). For equal keys this read is absent.

At F_i+2 install the latest (i-2) match in both repairs. This leaves the R0 base at S_(i-1) and the R1 masked override prepared independently of raw. At F_i+3 capture the corrected R1 raw value, or the identical R0 base for same-key. At E_i add the latest (i-1) match to both, so the arithmetic starts on exactly S_i. Equality masks are captured one edge before being consumed: R0 compares against the next Tx (pre-edge Pending) and current committing keys at F_i-1; R1 compares against the committing keys at F_i. Later fixes compare against C's already captured key fields in parallel with arithmetic. All high/low bank address parts are from the same full registered key. NEGATIVE i denotes no enabled records during startup.

The fixed-age amount delay has pre-edge x/y at taps 5/4 throughout the arithmetic A interval. Four partial sum stages use taps (1,0), (2,1), (3,2), (4,3) at F_i+1,...,F_i+4. Each adds its own disjoint width slice and carries exactly once to the next. The two low slices retain two epochs because the younger pair could overwrite them before E_i; the two high slices retain only one. This is a primal 6-word delay-only ledger; fewer than 6W input bits cannot reproduce six arbitrary raw words at the E_i window if all are held losslessly and no early consumption permitted. It is not a universal circuit-storage bound.

At E_i+1 register strip results/summaries; at C_i commit pair and emit lane0; lane1 emits C_i+1. In either lane, output clock minus input clock is 7. Induction over logical pairs and the prefix-overlay lemma proves correctness for every finite prefix and thus an indefinitely repeating key or arbitrary key stream. Neither bounded traces nor FPGA simulation replaces the induction.

## ECP5 realization, limits, and acceptance

The state layout is 4 depth banks, each 2048×72, physically 8×2048×9 DP16KD per bank. Pairs use exact one-hot read and write depth IDs: the read tag travels with the staged low address/OREG return; write one-hot enable is captured with the record at Tx/Pending. This is 32 blocks, filling their nominal bits including one padding bit per row. A canonical 64-bit bank's raw capacity lower bound is 29 blocks; one possible nonuniform dense layout is 4×7 banks at 2048×9 plus one 8192×2 macro for the remaining bit. The different no-depth-mux comparison design uses 32×8192×2; the 29-block construction neither has the same mux nor proves general timing. Neither count proves a LUT or FF lower bound.

A conflict-free, write-only port A and read-only port B allow a test of NORMAL write mode in the physically suppressed arm; assert no consumer of A's read output, no B write, exact bank/address mask, packed output register and matching primitive mode. The hostile-read arm is a test model, not a recommendation to admit real collisions. These inference and clock-to-data specifications require actual mapped verification.

Local floorplan objective: physical four blocks of each 9-bit stripe near that stripe's read-mux, repair flops, native arithmetic and Tx flops, and short regional copies of address / enable if route demands. Only group G/P, a few outcome controls, and upper bank tags need long shared routes. Four-way depth selection costs routing before repair. The local D'-to-result path no longer contains a 64-bit candidate correction; A adds the wrap/zero tests and B carries only boundary tags to the selected packets. This is an area/timing trade, not automatically better than canonical strip: deeply placed data mux, amount/selection fanout, and routing are measured separately.

The Lattice ECP5/5G datasheet FPGA-DS-02012-3.4, Tables 2.6/3.20/3.22, documents depth mode, 257 MHz primary clock tree maximum for -6 under listed commercial conditions, and a 1024×18 -8 example (272 MHz Normal/Write Through vs 214 MHz Read Before Write, both OUTREG). The latter is not a -6 2048×9 timing guarantee. None of those catalog example values proves that the design closes in 4 ns. The period must cover actual domain clock-to-Q + placed/routed datapath + setup + configured uncertainty at every stage, as well as internal macro clock requirements. Independently inspect same-config real reports across seeds, LUT sites including carry/logic, FF/DP16KD/DSP and exact critical endpoints. Source nominal FF count for this cut is above 1000, roughly 1476 including tags at W64/A13 before pruning/packing; meeting a <1000 goal requires a changed storage/recompute cut. No timing, area, production gate or board test is claimed by this proof. See the [primary datasheet](https://www.latticesemi.com/view_document?document_id=50461).

## Verification boundary

[Residue8.lean](Residue8.lean) checks the local subtraction and borrow equation, prefix composition, same-key pair semantics, ordered forwarding over an arbitrary list, and independence from the raw value during a covered collision. The physical schedule above is the refinement argument linking those lemmas to RTL; the Verilog netlist itself is not the subject of a Lean theorem. See the [FPGA reproduction and results](../fpga/README.md) for simulation and post-route evidence.

## Closed cost model

At a quiescent boundary, no implementation can use fewer than `K*W` bits
of total persistent state information under arbitrary initialization and
W-bit requests, without an external oracle. If two distinct initial banks
share a physical encoding, pick a key on which their balances differ and
request the larger balance. Exactly one of the two requests succeeds.
The identical physical encoding cannot distinguish them. [The Lean
lemma](Residue8.lean) proves the injectivity argument without assuming
where or how the representation stores the bits.

For K=8192 and W=64 this is 524,288 bits. Charge BRAM, distributed RAM,
registers, queues, tags and any other persistent state to the same
budget. With storage entirely in 18,432-bit blocks, this gives 29 as a
capacity lower bound, not a complete minimum for a given port, packing,
timing or feedback constraint. Unencoded binary rows attain the information
bound; the comparison does not claim that format attains the circuit and
timing objectives simultaneously.

A candidate must report a complete I/O-equivalent implementation, with
the same key/amount widths, initialization contract, one read and one
write per edge at most, II=1, L=7, and no fallback. Include preprocessing,
pending writes, encoded/decoded views, forwarding, address/bank selection,
and all other clocked and combinational logic. Include LUT RAM, hard
muxes, native carry, RAM, and any extra registers or duplicated controls
as their own resources. Moving a function to another stage or to a hard
primitive changes the ledger; it does not make the work disappear. A
fixed-stage lower bound is not added to another lower bound if the same
logic may satisfy both.

For this device, compare fixed tool revisions and common seeds, clock
constraint and interface. Report both the measured feedback arc and the
maximum across *all* setup paths on each route. If shortening a feedback
segment creates an equally long or longer path elsewhere, it does not
improve the clock. Under an explicit 4 ns limit, all paths must meet the
limit simultaneously, without relying on excluded startup or draining work.
Do not infer nanoseconds from abstract LUT depth. A circuit-wide claim of
LUT optimality additionally needs a specified primitive library and an
area lower bound or a verifiable exhaustive certificate for that model;
the current local bounds and measured implementation do not supply one.
