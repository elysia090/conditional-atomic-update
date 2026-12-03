# Four-depth paired feedback with two-bit transfer groups

Suggested FPGA optimization baseline: **B2 / 32 two-bit groups at W=64 / exact P,G,D0 at the recurrence register / local LUT4 next-table map**. The [five-depth bitwise pair](pair-pipeline.md) remains an independently runnable A/B reference with the same two slots and one logical read/write bank; this new model does not change it. B3 remains a higher-area exploration. This note proves a clock schedule and logic depths in declared models, not frequency, area, device compatibility, or timing closure after place and route.

## 1. Two-bit summaries and why the representation helps

For two-bit minuend s and amount d, put δ=s−d, P=[δ=0], G=[δ<0], D0=δ mod 4 and D1=(D0−1) mod 4. For incoming borrow β, outgoing borrow is G∨Pβ and the two result bits are Dβ. Each group is an exact transfer; composing adjacent transfers gives (P_H∧P_L,G_H∨P_HG_L). At W=64 there are 32 groups, hence five binary prefix levels. At odd W pad the most significant bit of both numbers with zero and discard its result; the added equality bit propagates borrow unchanged. An impossible amount is handled by the separate guard flag.

From the two raw word bits, ordinary XOR/XNOR and ANDNOT produce q_i=s_i⊕d_i, p_i=[s_i=d_i], g_i=d_i∧¬s_i and kill0=s0∧¬d0 in parallel. Then P=p1∧p0, G=AO21(p1,g0,g1); D0=(q1⊕g0,q0), D1=(XNOR(q1,kill0),p0). The expanded six-bit table (P,G,D0,D1) is therefore depth 2. But D1 is derivable from D0 in one gate per bit: low complement and high XNOR(D0high,D0low). Keep only four bits (P,G,D0) at the recurrence register.

There are exactly seven differences in [−3,3], all distinguishable from (G,D0), so **three bits suffice and are necessary** to encode observable transfer/difference values of a two-bit group. P is the fourth bit we deliberately retain, not a semantic necessity: reconstructing P by NOR(D0high,D0low) at the entry to a four-level prefix adds a serial gate on the named fan-in-three topology. On a LUT4 target one can instead explore fusing this NOR into the first prefix nodes: P_new=NOR4(D0_H[1:0],D0_L[1:0]) and G_new=G_H∨(¬D0_Hhi∧¬D0_Hlo∧G_L) use four inputs each. That is a mapping experiment, not a reason to start with the narrower register.

**Necessary/sufficient abstraction, not area.** At any cut fix the allowed suffix experiment and observables. If two states have the same cut code and some allowed common suffix distinguishes them, determinism contradicts exactness; conversely if the code's classes refine observation equivalence, the observation is well-defined on every reachable code. This supplies an abstract quotient, not a cheap encoder, implementable transition, port schedule, or depth bound. If arbitrary future inputs are allowed, debit 1 repeatedly to distinguish every pair of different balances; the true dependency survives. The group representation moves its useful transfer across the cut without clearing it.

## 2. Move the reads, then merge the forwarded tables before the cut

For pair i let F_i=2i+1 be collection, E_i=F_i+P be arithmetic entry, C_i=E_i+2 be logical commit, and S_i the state before pair i. Here P≥4 (possibly larger for real key/amount setup); P as a prep distance is separate from the group's propagate bit. Write W_i0 at C_i and W_i1 at C_i+1, absent when unchanged. Writes are whole words and distinct within a pair. Logical result bits appear at C_i and C_i+1; the slot latency is always P+3. Define negative pair writes to be absent.

| Activity for pair i | Edge | Same-edge bank write | Known version after repair |
| --- | --- | --- | --- |
| Read lane 0; hold a **word** | E_i−3 = C_(i−3)+1 | W_(i−3),1 | S_(i−2) |
| Read lane 1; repair both words with old pair i−2 forwards | E_i−2 = C_(i−2) | W_(i−2),0 | S_(i−1) |
| Capture corrected **base tables** | E_i−1 | previous pair i−2's second write | S_(i−1) |
| Capture exact next input tables with latest pair i−1 merge | E_i = C_(i−1) | W_(i−1),0 | S_i |

Only the first two rows issue reads for pair i. These adjacent read edges fill one port, not two; the write phases fill the other. The macro must sample the address on the edge with no additional output cycle, perform an enabled write, and return the correct noncolliding word, allowing arbitrary colliding read data if the write remains valid.

For each sample, the physical bank is an earlier prefix of logical full-word writes. A possible same-edge collision is an as-yet-unreflected write. Replace an older sample by its newest matching missing write, otherwise keep it; no matching missing write implies no collision. Thus R0 at E_i−3 repairs from held W_(i−3),1. At E_i−2 preserve R0 and repair it and newly sampled R1 by the known two records of pair i−2; use separately preselected older data and hit bits from that pair's commit, followed by one mux after SRAM. Both base words now equal S_(i−1) at their addresses. They have until E_i−1 to build tables; the base tables can be held over the latest pair i−1's B computation. The software groups this combinational step by its input edge; it is not an extra memory read.

For the latest pair let a,b,c be its guards for x,y,clipped(x+y), e its equal-key flag and C=e∧c. For the currently requested key let q0,q1 indicate matches to the latest pair’s two key addresses. Each possible updated data/table is X,Y,Z; include exact base from S_(i−1). In the recurrence **before E_i** use

    A = q0∧a
    B = ((q0∧e)∨(¬q0∧q1))∧b
    result = A ? (C ? Z : X) : (B ? Y : base).

If q0 and a, choose first or joint difference. Otherwise Y is correct precisely for same-key second-only or a matching distinct second row. Otherwise that row is unchanged. Including successful zero as a selected unchanged candidate is harmless. Each A,B,C can be one gate from a final borrow by prequalifying the key and feasibility bits. This merges raw/new at the **previous** edge, so Stage A does not start with another source mux. Ordinary physical data uses the simpler (phase0∧a)?(C?dz:dx):dy; outgoing-write enables use the same four prequalified terms as the earlier pair proof. Two-read protection is safe for any key patterns, including an indefinitely repeated key.

For every edge the committed-state decoder is the physical bank overlaid with the one optional delayed W_i1 after C_i. The ordered list of accepted-but-uncommitted slots extends that decoder to the entire accepted prefix. Each Stage A entry sees S_i by the base+latest merge; pair correctness gives the next logical commits and observed bits. Physical drain changes no logical state. The latency calculation C_i+j−(2i+j)=P+3 for j=0,1 holds during arbitrary failed, zero, same-key and odd-tail episodes.

## 3. What exactly closes at four modeled levels

**A, E_i→E_i+1.** The exact input table is already registered. Take four group prefix levels. Retain its local D0 bits and partial P/G at the cut. In the portable fan-in-three variant, use the same cycle to prepare for each next amount t the two possible tables T(D0,t), T(D1,t) independently of previous group borrow. D1 decode takes one gate and local table construction takes two, in parallel with the four-level prefix. Store the prepared choices.

**B, E_i+1→C_i.** Finish the remaining group prefix level. Incoming borrow β selects between each candidate's two words/tables (one gate). The raw-inclusive latest merge spends two mux levels. Physical write data and ordinary older-word forward also finish within one prefix level + one candidate select + two mux levels. The guard/qualified enable expressions fit the same stage. This proves **4 + 4** in the fan-in-three model with portable pretransforms stored. A five-level bit prefix using W raw bits and a separate after-edge raw/forward mux is not this topology.

**FPGA candidate with the same P4 record, no speculative-table FFs.** Both T(D0,t) and T((D0−1)&3,t) are functions of four bits (D0 low/high and future amount low/high). Form all fields as two sets of four-input LUTs *in B in parallel with its remaining prefix level*, then the same borrow select and two muxes. Use the following INIT constants, bit index D0+(t<<2), column (P,G,D0low,D0high):

| Prior group borrow | P | G | D0 low | D0 high |
| --- | --- | --- | --- | --- |
| 0 | 8421 | 7310 | 5a5a | 639c |
| 1 | 1842 | e620 | a5a5 | c639 |

The actual synthesized map must retain a single LUT for these outputs or equivalently fast logic; the model tests their truth tables, not a place/route result. The stored-P version keeps the A critical path independent of whether the mapper can pack P reconstruction. The 3-bit pure-Δ variant is an optimization experiment, not a second supported design. Expanded six-bit templates are a simple structure control for synthesis and formal comparison.

**Data FF count at W64 (exclusive of metadata, phase/output tags, waits, or multiplier effect of FPGA packing).** Three arithmetic lanes ×32 groups. For the exact P4 input at E_i, 384 bits; the already repaired base table is also 384 bits, held until consumed. Physical raw lane 0 is a separate 64-bit word; holding the selected old full-word forwards can cost two further 64-bit words plus hit bits, and the logical one-delayed-write record is one 64-bit word plus key/enable. At E_i+1 the retained partial P/G (2) and D0 (2) use 384 bits.

| B2 comparison, W64 | Independent speculative next-table FFs at E_i+1 | Data FFs at that prefix cut |
| --- | ---: | ---: |
| Expanded T6, generic | 3×3×32×2×6 = 3,456 | 4,032 (576 current+3,456) |
| P4, generic | 3×3×32×2×4 = 2,304 | 2,688 |
| P4 live / Δ3 speculative, generic | 3×3×32×2×3 = 1,728 | 2,112 |
| **P4 + local LUT4 next-table map** | **0** | **384** |

For the hybrid, decode both speculative P values from D0 in parallel with the one remaining prefix level, before borrow selection; this preserves the abstract depth with extra logic. These are specific register-cut bit counts, not whole-chip FF percentages. The LUT version can trade those FFs for up to 3×3×32×2×4=2,304 four-input next-table output functions before sharing/mapping, plus selectors. Expect fanout and routing costs. The 3×32×5-level dense prefix has per lane 129 potential combine sites (32×5−31), at most 258 cells per lane; not every site must survive pruning.

**Setup is separate.** With unit placeholder τ, the two arithmetic bounds include FF clock-to-output + 4τ + appropriate FF/macro setup. Raw lane0 has SRAM clock-to-output or held-forward output + 1 mux + raw-word capture; raw lane1 and older lane0 repair have max(SRAM clock-to-output, captured forward output) + 1 mux + 2 generic table gates + base FF setup. The SRAM address/data setup, read control, phase/address select, mask/decode fanout, serializer, and each pipelined amount/key prep stage have independent constraints. P grows if address preview and compare/prequalification cannot meet these. Clock slack, not just LUT count, decides the FPGA result. A one-step natural carry-chain reference, if compared later, uses the identical memory contract.

## 4. B3 comparison (whole-cycle checked, not the baseline)

Three slots can also give 4/4/4 with the same generic cells and one bank, at higher cost and fixed P+5 latency. Share seven nonempty subset subtract lanes: each subset S is anchored at its least slot index and uses the clipped sum of its selected original amounts. For owner view v, forbid any nonmatching/invalid slot in its branch guard by a prequalified key mask, so at a reached nonempty leaf all S keys match v. The empty branch uses its old word (three passthroughs). A depth-three speculative mux tree chooses from simultaneous guards and candidate outputs, not serial guards. Return each original slot's bit from its own view; write only canonical owners that change (the tree's parallel leaf flag is precomputed sum>0).

At C_j latch all current owner's snapshots/next leaves, and serialize physical writes C_j+1,+2,+3. Three early next-base reads are at C_j−3,−2,−1. At the earliest edge the preceding-previous final write may collide; retain that one word and the three newer owner snapshots. Matching newest snapshot dominates; otherwise repair the old last write, else raw. The two later reads need only the three older snapshots. This is the same ordered overlay lemma and stays one read/write per edge. Latest raw base or one of three prior owner leaf records is selected with two mux levels, then two prefix levels in A. Middle has four prefix levels and parallel local pretransforms. Final stage has guard/difference/new leaf (one) then at most three tree muxes; the physical phase selection is off that recurrence. Phase/key selection and raw sample repair use earlier prep; the earliest raw correction has at most three mux levels then one leaf.

The seven shared lanes are necessary/sufficient **within the static state-threshold basis** in the worst same-key three-slot case: amounts [4,2,1] on three state bits produce eight adjacent result vectors, so seven cuts are necessary. Seven subsets suffice with the gating above. This same witness also has identity-wire result bits, directly refuting a general gate or area lower bound. Retaining only p,g leaves is enough (q=¬p); useful area counts are up to seven dense prefix lanes versus three, and seven future amounts × ten source words (including three passthroughs) worth of local transforms. The final per-row leaf selection may replicate many trees. This larger branch/metadata/area surface and +2 cycles are why it remains research, not the new FPGA baseline.

## 5. Evidence and physical acceptance gate

Run this exact P4 model with `python3 -B research/pair_pipeline_group4.py`, and the A/B reference with `python3 -B research/pair_pipeline.py`. The P4 model checks sampled versions, all accepted prefixes, exact result edges and all small transfer truth tables. An independent expanded-table cycle model was also checked separately; the generic pretransform-register design and the LUT4-local design are **different structural realizations**, not two synthesized measurements. B3 has separate per-edge and arbitrary-collision evidence, not a second mode here. These are functional/structural proof artifacts, not measured RTL.

For the first controlled route, fix W,K and common P≥4, use the same synchronous 1R1W primitive and output pipeline off in both pair designs, and capture memory-port/address timing in addition to logic paths. Lattice ECP5's [memory guide FPGA-TN-02204](https://www.latticesemi.com/-/media/LatticeSemi/Documents/ApplicationNotes/EH/FPGA-TN-02204-1-4-ECP5-and-ECP5-5G-Memory-Usage-Guide.ashx?document_id=50466) distinguishes the PDPW16KD pseudo-dual primitive and NOREG/OUTREG latency; do not assume real mapped mode or cross-port collision behavior solely from primitive name. W=64 may require width-stripes of physical EBRs behind the **same** one logical read/write port; record actual mapped cells. If a selected macro forbids same-row access or not just read data is affected, use a separately verified collision-suppression/snapshot design instead of pretending the old proof applies. Run independent sequential/latency formal miter on exact emitted Verilog and compare routed constraints, MHz/ns, LUT/FF/BRAM, II and latency; only then promote a smaller encoding if it wins.
