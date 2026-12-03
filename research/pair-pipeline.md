# Paired conditional atomic update

A constructive answer for the README specification: pair consecutive input slots, evaluate the true two-request transition with three parallel subtractors, and split its state-dependent prefix network across **two clock cycles**. A pair commits every two cycles. The interface accepts one request each cycle and produces one result each cycle after filling. This note proves the protocol and quantifies an explicit gate model; it does not report device timing, RTL implementation, or optimality at ordinary widths.

## 1. Exact pair transition

Let the state width be W ≥ 1, U = 2^W, the amount width be A ≥ 1, and the finite key set be nonempty. Compute t(z) = min(z,U). For any state s in [0,U), s ≥ z iff s ≥ t(z). Represent t(z) by W low bits and a separate “impossible” bit for U. The preprocessor forms x = t(amount₀), y = t(amount₁), and z = t(x+y). The latter is t(amount₀+amount₁): if either operand is ≥ U, both sides saturate; otherwise the operands are unchanged. In hardware, if either impossible bit is set, saturate directly; otherwise add the two low words with an extra carry bit. A W-bit wrapping sum is incorrect.

For each pair, get the current words s₀ = M[k₀] and s₁ = M[k₁]. Generate all three (guard, candidate) results in parallel:

| Lane | Guard | Candidate, modulo U |
| --- | --- | --- |
| X | a = [s₀ ≥ x] | dₓ = s₀ − x |
| Y | b = [s₁ ≥ y] | dᵧ = s₁ − y |
| Z | c = [s₀ ≥ z] | d𝓏 = s₀ − z |

For a sentinel amount, the guard is false and the candidate is irrelevant. Write masks prevent a false candidate from taking effect. Let e = [k₀ = k₁]. Let C = e∧c, Y = e∧b∧¬a, and J = ¬e∧b. Commit as follows:

- Return (a, C∨Y∨J).
- Write k₀ iff a∨(e∧b). Its value is d𝓏 when C, dᵧ when Y, otherwise dₓ.
- Write k₁ iff J, using dᵧ. There are no two writes to the same key.

**Proof.** If e is false, C and Y are false, and the two guarded writes act on disjoint keys. This is exactly the two sequential steps. If e is true, s₁=s₀=s. When a is true, the second request may debit iff s−amount₀ ≥ amount₁ iff s ≥ amount₀+amount₁, which is c by saturation. When a is false, the first leaves s unchanged and the second may debit iff b. In the first case, c implies a; if both succeed the selected d𝓏 is the ordinary nonnegative difference. If only the first succeeds the selected value is dₓ. If only the second succeeds, Y selects dᵧ. If neither succeeds, neither key is written. This establishes both result bits and the final state for any valid widths, keys and values.

A missing lane is represented internally by debit zero at a fixed valid key; suppress its output. Debit zero is the identity on the state, including when its key coincides with the other request. This does not require a real second request to finish an odd-length stream.

## 2. Clock, memory and stream refinement

Number rising edges from zero. Frame j takes input slots 2j and 2j+1. Form it just after the latter edge. Use a fixed P ≥ 1 cycles of amount/key preprocessing (possibly padded). Groups are separated by two edges all the way through this feed-forward preprocessor. At E_j = 2j+1+P, stage A begins from the state committed by the preceding group. At E_j+1 the register between A and B captures the prefix cut. At E_j+2 stage B commits both decisions. Put bit 0 on the output in cycle E_j+2 and bit 1 in the following cycle. Both external latencies are L = P+3. A pair of result bits and validity bits suffices for this serialization, since the next pair commits two edges later.

Use an explicit **two-read/two-write register file**, with combinational reads of the post-edge flip-flop state. The single commit edge makes the preceding pair's state available for the new pair's stage A: E_{j-1}+2=E_j. Distinct-key pairs may need two writes at that edge; do not assume a single write port or hope that arbitrary keys fall in different banks. Same-key pairs write only once. A true concurrent-read/write memory whose synchronous read outputs give *old data sampled at that same edge* can implement the same schedule if each such read is overridden by a matching, actually enabled write from the just-committed pair. Latch at most two write records and compare against both read keys. Since writes in a pair have distinct keys, at most one can match each read. This provides the same post-edge words even when every adjacent pair conflicts. A macro with extra full-cycle read latency, a port scheduling conflict, or undocumented read-during-write behavior needs a separately proved schedule and cost; this document gives none. The bypass has a real timing/area cost and is not included in the register-file example below.

**Induction at commits.** Base: the first stage-A read sees M₀. Step: given the correct prefix state at E_j, both reads see that state. The exact pair lemma supplies both sequential bits and the state after these two slots, including identity padding. The next group sees exactly that state. This proof does not bound dependence-chain length; it applies repeatedly even if all keys are equal.

**At every edge, not only commits.** Define the abstract state of the physical machine to be its committed register file followed by the sequential effects of the not-yet-committed accepted requests in their existing order (older evaluation registers, preprocessor, then the partially collected pair). Offering a request appends it to that representation. Advancing a pipeline stage just moves a representation boundary. Committing a pair replaces the first two internal effects by their composition, which the lemma proves identical; padding contributes the identity. Already-committed results in the serializer are not pending effects. Hence the representation decodes to exactly every accepted prefix, and returned results are ordered with the stated L. If inputs stop, idle clock slots flush pending work; there is no occupancy-dependent latency. This is a refinement for the given update/result interface, **not** a claim that an unrelated external read of the raw register file exposes arbitrary intermediate accepted states at the same edge.

The machine has a slot parity bit, fixed registers for collection, preprocessing and the two feedback stages, and a fixed result register. It holds no list that grows with the stream. Parallel arithmetic candidates are discarded before they write; there is no architectural speculation, rollback or replay.

## 3. Feedback circuit and clock bounds

Use a unit-depth, fan-in-at-most-three Boolean cell model with ordinary unary/binary gates, XOR/XNOR, AND with one inverted input, OR3, AO21 = (p∧g)∨h, and a 2-to-1 mux. Fan-out, physical wiring, slew, FF delays, placement, and technology mapping are not assigned these unit costs. All amounts, their impossible bits, e and address decodes are available at the appropriate input registers, not fed back. Choose P large enough to split the feed-forward preprocessing into stages on the chosen clock; it never reads state. Put the key decode and amount precompute delays on the full-clock check, not on a claimed zero-cost path.

For each bit i from least significant upwards, use qᵢ = sᵢ⊕dᵢ, pᵢ = [sᵢ=dᵢ], and gᵢ = dᵢ∧¬sᵢ, where d is the W-bit low amount. The borrow transfer is B ↦ gᵢ∨pᵢB, directly by the truth table of a one-bit subtract. For adjacent low/high groups L,H, composition gives P = P_H∧P_L and G = G_H∨(P_H∧G_L). It is associative as composition of Boolean maps, and one dense doubling level takes one cell for each output in parallel. After h = ceil(log₂ W) levels each bit has its inclusive prefix. The incoming borrow to bit i is the preceding prefix G (zero for i=0), so the difference adds one XOR. The lane guard is ¬(impossible ∨ final borrow). This proves the implementation of the three candidate lanes independently of the selection proof.

One explicit baseline is a **single-step dense carry/borrow prefix**, not ripple carry or an extra comparator on the critical path. It uses the same unit cells, width and amount-only preprocessing, the same key/memory contract, and a write enable driven by the borrow rather than a second W-bit compare. Its structural arithmetic depth to difference and enable is h+2. It can use the same register-file technology with only one read and a cheaper single guarded write. No baseline is artificially forced to use redundant ports or wait an extra cycle.

For the pair, put the first j of the h levels after local g,p,q in stage A, and the remaining h−j in stage B. This is a **register on the feedback loop**; slowing only the result serializer would not do this. After the final prefix in B, C can use one AND-with-inverted-input cell on the Z borrow and the precomputed e∧[z<U]. The second-only selector Y uses two levels from the borrows (compute e∧b using precomputed e∧[y<U], then AND with ¬a). The differences are ready in one level. Two data muxes select d𝓏 versus (Y ? dᵧ : dₓ). The data to the first write port is therefore ready within four levels after the prefix. Both write enables are ready within two levels, and the two result bits within three. The arithmetic bounds are:

    stage A     1 + j
    stage B     h − j + 4
    clock       min(0 ≤ j ≤ h) max(1 + j, h − j + 4)
               = max(4, ceil((h+5)/2)).

The last equality follows by putting the split at the closest integer to the crossing j=(h+3)/2, clipped to [0,h]. For W=64: h=6, j=4 or 5, the pair arithmetic clock bound is 6 versus 8 levels in the named baseline topology.

**Count the register file too.** For K>1, a simple read has one AND per row-bit and an OR3 tree; put R = 1+ceil(log₃ K). For K=1 use wires, R=0. The baseline's per-row enable adds one address AND, then one state mux. Its generic full structural bound is R+h+4. In the pair the row enables are each write enable AND the corresponding decoded key. Let Q' be the OR3 of old Q masked by no row write, data 0 masked by row write 0, and data 1 masked by row write 1. The logic is valid because the enables are mutually exclusive. From the final prefix the enables plus decode take at most three levels, the keep data term at most five, and the output OR3 at most six including the four-level data path. Thus the **register-file data-path** bound is

    max(R + 1 + j, h − j + 6).

The chosen split is the closest integer to the intersection j=(h+5−R)/2, clipped to [0,h]. At W=64,K=16, R=4, j=3 or 4 gives 9 versus the baseline's 14 in this explicit netlist model. This is not a whole-design clock measurement. Actual clock closure is the maximum over these feedback stages **and** decode/preprocessing, serializer, read and write macro paths, placement/routing, FF/clock overhead and any added forwarding. The example is also not a claim that a redundant-state baseline or a different mapped adder has depth 14.

**What a lower bound can claim.** For any one-cycle implementation with binary-only state feedback, equal key known and no stored state-dependent summary, fix a legal amount of one and W≥2. The next MSB depends on every input state bit. If the current MSB is one and all other low bits are zero, changing any single low bit changes the next MSB. If one low bit is one, changing the current MSB also changes the next MSB. A depth-d gate in the specified fan-in-three model can depend on at most 3^d state bits, by a union bound on its predecessor cones. Therefore any such one-step binary feedback circuit has depth at least ceil(log₃ W), even with arbitrary amount precompute. This lower bound is not tight at ordinary widths; it does not let us claim the paired design dominates every possible binary circuit at W=64 or W=128. For K fixed in this abstract model, the two-stage design has clock depth (log₂ W)/2+O(1), eventually below (log₂ W)/log₂ 3 for that restricted one-cycle class. Other state encodings, different gate sets, and usable physical Fmax remain unresolved.

## 4. Resources, limits and falsifiers

For fixed K,W,A the storage is KW state bits plus finite pipeline registers: the amount/key feed-forward pipeline can use O(P(A+W+K+log₂K)) bits with simple staging and decoded keys; the prefix cut saves at most 9W q,g,p bits for three lanes plus flags and keys/decodes. The 2R/2W flip-flop array costs O(KW) gates and approximately doubles datapath ports versus one-step storage; the state itself is not duplicated. Each dense prefix has at most W·h combine positions with up to two cells per position. Three lanes cost at most 6Wh combine cells plus O(W) local and late data gates. Amount preprocessing adds an amount-width saturation reduction and one feed-forward widened sum. This is a constant-factor arithmetic lane increase over the named dense baseline, not a promise of acceptable area for every K. If port area is intolerable or memory dominates, that is an experimental rejection criterion, not hidden under the arithmetic bound.

Simple counterexamples:

- With s=8, amounts (7,2), both tests against the old state pass, but the second must fail.
- With s=5, amounts (6,4), rejecting the whole pair because the sum is too large loses the second success.
- For W=3, s=7 and (5,5), a wrapped sum is 2 but the second request must fail.
- Without same-edge forwarding on old-data memory, consecutive groups that each debit 1 from the same initial state 1 can both falsely succeed.
- An idle second input slot must not hold the first request forever. Fixed-phase identity padding avoids this.
- At a fixed finite initial value there cannot be indefinitely many successes of strictly positive debits. There can be indefinitely many zero successes, indefinite failures, and an arbitrary-length mixture: at state 0 alternate amounts 1 and 0. Neither the design nor proof assumes a finite bound on the length of a run of requests.

## 5. Evidence and next tooling

Run the stdlib-only executable model and oracle from the repository root:

~~~sh
python3 -B research/pair_pipeline.py
~~~

It checks the borrow network at all cuts for small widths, saturated same-key composition, every four-slot stream at the stated small configuration (including both memory policies), odd tails, long directed dependencies and fixed-seed wider cases. Each trace checks fixed-latency output, the logical state at every accepted prefix, and the physical state after drain. These are finite checks against an independent direct subtract oracle, not a substitute for the proof. The Python bit masks vectorize a Boolean network; Python timings are not the circuit model.

Next, use **Lean 4 core/Std and Lake** to mechanize the Nat pair lemma, saturation, ordered-prefix refinement and latency before formalizing the BitVec implementation or gate model. Pin the tested version with lean-toolchain and a minimal lakefile.toml. Add mathlib only if the later circuit/finite-set proof justifies it. [Lean's project setup](https://lean-lang.org/functional_programming_in_lean/Hello___-World___/Starting-a-Project/)

Then use **Hardcaml** for the two hardware families and their width, key-capacity and split sweeps, with explicit hierarchy at preprocessing, the prefix cut, and commit/forward. Pin OCaml, Dune, Hardcaml and transitive dependencies with a project-local opam switch and lock file. Record generator inputs and generated Verilog hashes. Check that exact Verilog against an independent sequential/latency miter in SymbiYosys, then simulate traces in Verilator. This gives a hardware check independent of the abstract Lean theorem and of the generator. Source names may change in synthesis. [Hardcaml RTL generation](https://docs.hardcaml.org/hardcaml-docs/designing-circuits/rtl_generation/), [opam lock](https://opam.ocaml.org/doc/man/opam-lock.html), [SBY](https://symbiyosys.readthedocs.io/en/latest/quickstart.html)

For later Omarchy runs, pin the official OSS CAD Suite release and archive SHA-256 locally instead of relying on the rolling system toolchain. Run Yosys plus nextpnr-ecp5 on both datapaths with identical width, key capacity, memory technology, FPGA part and speed grade, clocks, constraints and seeds. Keep a path breakdown, LUT/FF/memory/port counts, and explicitly report unconstrained or failed configurations. Post-route timing is a device/tool result, not a Lean conclusion. This initial artifact adds no Lean, OCaml, RTL or CAD dependencies. [OSS CAD Suite](https://github.com/YosysHQ/oss-cad-suite-build), [nextpnr-ecp5](https://github.com/YosysHQ/nextpnr#nextpnr-ecp5)
