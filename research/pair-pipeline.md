# Paired conditional update with one bank and a fused leaf cut

This answers the [research question](../README.md) constructively: one read port and one write port on a single canonical bank of K≥1 W-bit rows, one input slot accepted every clock for any key sequence, and each result exactly P+3 clocks later. The two-stage feedback network below has a structural depth of 5 per stage at W=64, versus 8 for a named retimed one-step prefix using the same bank and cell model. This is not a device timing or equal-area claim.

## 1. The pair lemma

Let U=2^W. Clip each amount by t(v)=min(v,U), representing U by a low word 0 and an impossible flag. For any legal state s, s≥v iff s≥t(v). Form the clipped pair amounts x,y and z=min(x+y,U) in the feed-forward prep stages. An impossible amount or carry-out from adding the two low words saturates the sum; a W-bit wrapping sum is wrong.

Let s0,s1 be the words for the two keys, e indicate equal keys, and compute three subtract lanes in parallel:

| Lane | Guard | Modulo-U difference |
| --- | --- | --- |
| X | a=[s0≥x] | dx |
| Y | b=[s1≥y] | dy |
| Z | c=[s0≥z] | dz |

Use C=e∧c. The result bits are a and C∨(b∧¬(e∧a)). Enable the first write iff (a∧x>0)∨(e∧b1∧y>0), and the second iff ¬e∧b∧y>0, where b1 is the returned second bit. The first data is a ? (C ? dz : dx) : dy; the second data is dy. Disabled data is irrelevant. Both enabled records have distinct keys.

**Proof.** Different keys commute, and use the individual guards. At the same key, if the first debit succeeds, the second can succeed iff the original state covers their sum, c. If the first fails, the second sees the original state and uses b. Thus a successful same-key pair uses the joint difference if both succeed, dx if only the first succeeds, and dy if only the second succeeds. Amount zero still succeeds but changes no word. No external write-side effect is specified, so suppressing a zero-change write does not change the operation. An absent input slot is a zero at a fixed valid key with its own output suppressed. This is an identity, not a reason to stall for a second request.

A useful limit on compare-based descriptions follows immediately. For fixed same-key amounts, the second result is [s≥z]∨[y≤s<x]. Among Boolean combinations of predicates [s≥T], the number of its distinct interior transitions is necessary and sufficient; a formula cannot change where none of its atoms changes. If y=0 there is no transition. If x≤y, only z matters if interior. If 0<y<x<U, y and x are needed, plus z if not saturated. If x=U and 0<y<U, only y remains. This is not a circuit lower bound.

**The dependence survives; the intermediary word need not.** For an exact update F_x and any next predicate P, its pullback is ([s<x]∧P(s))∨([s≥x]∧P(s−x)). With P(s)=[s≥y] this gives the second guard above. Different drained balances are distinguishable by future inputs: if s<t, s+1 successive debits of 1 distinguish them even at amount width one. (A single next request need not separate states when its amount width is smaller.) Across keys, probe a differing row. Thus at least KW bits of distinguishable state must survive at a common drained phase, not necessarily as a canonical binary word on a particular feedback edge. A fixed known suffix has a separate finite observational partition if its final word is not observable. Rewriting the transition into leaf coordinates removes word reassembly, not the true dependence on the earlier state/borrow.

## 2. One overlay lemma, both reads

**Bank contract.** Both ports may sample the same edge. A whole-word write succeeds. The read address is sampled at that edge, noncolliding data is correct during the following cycle, and a colliding read word can be arbitrary so long as the write and later/noncolliding reads remain correct. No independent client observes the raw bank during an update. This schedule does not cover an extra output register, nonconcurrent ports, or failure of a collision write. These are contracts of the selected primitive, not assumptions about all SRAM. For examples of these separate properties see [simple dual-port RAM](https://docs.amd.com/r/en-US/ug573-ultrascale-memory-resources/Simple-Dual-Port-Block-RAM), [collision behavior](https://docs.amd.com/r/en-US/ug573-ultrascale-memory-resources/Address-Collision) and [read latency](https://docs.amd.com/r/en-US/ug573-ultrascale-memory-resources/Read-Operation).

**Overlay lemma.** A read is sampled from a prefix of an ordered sequence of enabled whole-word writes. To read the final version, replace the sample by the newest matching write in the unreflected suffix, if any. Otherwise keep the sample. If there is a match, its last value is exactly the target, regardless of the raw word. If there is no match, the row is unchanged by the suffix and no same-edge write can collide (a possible same-edge write belongs to the suffix). This proves the result even for an arbitrary same-edge collision word. The same selection works after applying any deterministic function to each word.

**Physical relation.** Let S_i be the logical state before pair i. When pair i commits, its first record W_i0 is written at C_i; its second W_i1 at C_i+1. Inductively the bank before C_i is S_i, between those edges it is S_i with W_i0 applied, and after the second it is S_(i+1). Records not enabled are absent. The pair's A/B cut is captured at C_i−1 and held through the sampling at C_i+1, when the next cut replaces it *after* sampling. Thus the second write may use the same old combinational cut; holding a record for the decoder does not put another data mux on the physical path.

Form pair i at F_i=2i+1. Use P≥3 for amount/address/compare preprocessing (increase it if necessary). Set E_i=F_i+P and C_i=E_i+2. Stage A starts at E_i and stage B at E_i+1. Since E_i=C_(i−1), the read/repair schedule is:

| Pair i sample | Edge | Physical write at that edge | Suffix to obtain base version S_(i−1) |
| --- | --- | --- | --- |
| Lane 0 | E_i−2=C_(i−2) | W_(i−2),0 | W_(i−2),0 and W_(i−2),1 |
| Lane 1 | E_i−1=C_(i−2)+1 | W_(i−2),1 | W_(i−2),1 only |

The table's newest matching repair is provided by the same forwarding logic below; negative-index records are absent. These two adjacent read edges cover every pair with no two reads on one edge. Each older repair has a cycle to build base leaves. At E_i, apply the overlay lemma again to the already-correct base and the just-committed W_(i−1),0/1. Selection may occur in the **leaf domain**, by the lemma's final sentence. The words entering pair i are therefore exactly S_i. The first pair sees initialization; this argument and the pair lemma induct for any finite prefix, hence no finite dependency-length assumption is needed.

**Observable state and latency.** Between C_i and C_i+1 the committed-state decoder overlays the one optional pending second write on the bank. Appending ordered, accepted-but-uncommitted pairs/slots to that state decodes the full accepted prefix. Commit replaces the oldest two pending effects by their equal composition; physical drain leaves the decoder unchanged. The first bit appears at C_i and second at C_i+1, so both have latency P+3. Idle, failure, same-key or collision never alters the schedule. A separate raw bank reader before drain would not in general see the logical state.

## 3. The fused feedback path

Use the explicit gate model with unit fan-in≤3 cells: unary/binary operations, XOR/XNOR, AO21, OR3, and a 2:1 mux. Wiring, actual macro and FF timing and fanout are not assigned unit delays. Model normalized low-bit subtract leaves q=s⊕d, p=[s=d], g=d∧¬s. A bit transfers incoming borrow β to g∨pβ; composing adjacent groups gives (G_H∨P_HG_L,P_HP_L). Associativity follows from function composition. A dense doubling prefix thus has h=ceil(log2 W) levels; the borrow into bit i is the prefix out of bit i−1. It gives the final difference q⊕β and the guard ¬(impossible∨last borrow).

**Shared write/forward selection.** For the physical bus let f0 be commit phase and f1 the other phase. For forwarding let f0,f1 be the comparisons between the desired key and the two possible write keys. Compute these and all amount feasibility/positivity combinations before the relevant cut. For any sort of data with lane values X,Y,Z, the selected word or leaf data is

    (f0 ∧ a) ? (C ? Z : X) : Y.

A separate enable/hit is the OR of four terms: f0∧a∧[x>0], f0∧C∧[y>0], f0∧e∧b∧¬a∧[y>0], f1∧¬e∧b∧[y>0]. The first, second and fourth each take one gate from their final borrow; the third takes two. Apply OR3 to the three shallow terms and OR2 to the result and third, for at most three levels. The control f0∧a also takes one gate from the borrow, as feasibility and f0 can be precombined. Thus the two data muxes include physical phase **or** forward source selection, not two muxes plus a third. When both address comparisons match, the pair is same-key and its second write is disabled.

**Move the next leaves across the cut.** The advanced reads supply base leaf registers for the three next amounts. For each possible newer write-word bit, the held subtract cut supplies q and its completed prefix supplies β, so the bit is q⊕β. For next amount bit t its new leaves are exactly:

    q' = (q ⊕ t) ⊕ β
    p' = XNOR(q ⊕ t, β)
    g' = β ? (t ∧ q) : (t ∧ ¬q).

Compute q⊕t and the two AND terms from the held cut and known future amount **in parallel** with the remaining prefix. Once β arrives, any new leaf takes one more gate. Apply the shared selection directly to these leaf fields; do not write a forwarded word and then regenerate leaves. At E_i Stage A selects base or newer *leaf fields* using the qualified hit, spending one mux, and goes directly into its part of the prefix. Feasibility is carried separately from the next amount sentinel.

**Clock bound.** Cut after j binary prefix levels. Stage A is bounded by 1+j. Stage B is max(1,h−j)+3, including the parallel pretransform, final borrow-to-leaf, and shared decoder. Whole-word forwarding for the earlier read repair fits that B bound too. The minimum modeled feedback depth is max(4,ceil((h+4)/2)). At W64, h=6 and j=4 yield A=5 and B=5. Independently close the old raw repair (one mux and a leaf), address/keys/setup, phase, prep and serializer. Actual SRAM and FF timing, buffers, fanout and routing can change the complete clock even between these same logical designs.

A fair **named one-step baseline** can also advance its read one edge, repair with the older same-edge write, and use the same fused data-to-next-leaf formula for one candidate. Its one-loop topology is input mux + h prefix + final leaf, h+2 (8 at W64). Neither 8 nor 5 is a general optimum. For canonical binary state with no state-dependent summary, a one-cycle conditional decrement by 1 at W≥2 has next MSB = current MSB AND [some low bit is set]. It depends on all W bits, hence fan-in 3 gives only ceil(log3 W) as a general depth lower bound in that restricted class. Other state encodings or a different library can change this. The lookahead here adds a constant number of transformed leaf fields per bit and more prep registers, not a replicated K×W bank; it is not the same constant gate count as the baseline.

## 4. Why one read and one write is a design point

**A bounded cold-prefix lower bound.** With an uncached bank of canonical addressed words, choose T distinct unseen rows and debit 1, with all those rows initially 1. A row must be read before its result: without that read, substituting 0 at that row leaves every prior observation identical and changes the required bit. All T rows must change in the logical state. If only B changed rows may remain as committed-but-not-written overlay exceptions at the final result, at least T−B full-word writes must already have happened. If q row copies were prewarmed, charge at least T−q reads instead. A single port that may read **or** write per clock has only T+L slots by the final result, starting with the first accepted slot and no uncounted prefetch. It cannot perform 2T−q−B actions when T>L+q+B and K permits those keys. The bound is about that finite prefix and bank contract, not endless strictly positive debits at fixed finite state. A memory that actually combines read/modify/write in one operation, multipumping, a replicated/shadowed state, or other encodings are different resource models. Fixed banking alone does not guarantee arbitrary-key progress if all chosen rows map to one bank.

This lower bound does not imply that a failed/zero request consumes both ports. The implemented negative or zero-change result writes nothing. With no state information, an otherwise ordinary positive amount can need a read even when it ultimately fails. An amount identically zero or impossible at this W has a state-independent result and can in principle skip the read too. An exact touched-key cache can avoid repeated reads and delay dirty writeback until eviction when the raw bank is not observable; that is a different proof/data path, not a claim about this clock. A full area/time comparison should report both worst cold prefixes and hot reuse, not equate port capacity with traffic.

**A collision-forbidding macro needs a different read contract.** The same architecture can in principle suppress a physical read whenever its address equals the known possibly-writing address at that edge, before any guard is available. To replace even skipped reads whose write later turns out to be disabled, forward the touched row's exact *post-pair* snapshot, including unchanged failure/zero values. The snapshots are R0=a ? (C ? dz : dx) : ((e∧b) ? dy : s0) and, at a different right key, R1=b ? dy : s1. For the first sample, equality with older key 0 gives its R0; for the second, equality with the older distinct key 1 gives its R1, held until drain. If equality is false there is no possible collision. This adds old-word/snapshot retention and early read gating; the equality is not a guess about success. It is not the executable mode below.

## 5. Executable evidence and next step

Run the single standard-library model and independent integer oracle:

~~~sh
python3 -B research/pair_pipeline.py
~~~

The test checks both advanced sample edges, their older version and collision repairs, complete final leaf fields against direct subtract leaves, every accepted-prefix decode, exact output clocks, no zero-change writes, and the physical bank after drain. It includes all small collision outputs in a direct enumeration and old/new/arbitrary cycle policies, distinct and repeated keys, idle/odd tails and width/saturation cases. These checks are finite and do not implement a second memory path.

The next proof layers are Lean 4 core/Std with a pinned Lake project for the abstract order/overlay theorem, then exact Hardcaml-generated Verilog under an independently written SymbiYosys miter (use arbitrary collision data) and Verilator. Compare actual memory macro modes and routing with the same part, clocks, width, capacity and seeds in Yosys/nextpnr, recording area, complete paths and unconstrained cases. Pin toolchain and generated artifact hashes before interpreting measured Fmax. No RTL or installation is part of this artifact. [Lean](https://lean-lang.org/functional_programming_in_lean/Hello___-World___/Starting-a-Project/) · [Hardcaml](https://docs.hardcaml.org/hardcaml-docs/designing-circuits/rtl_generation/) · [SBY](https://symbiyosys.readthedocs.io/en/latest/quickstart.html)
