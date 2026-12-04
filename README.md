# Fully Pipelined Conditional Atomic Update

A keyed conditional debit that accepts one request per clock and returns
its result two clocks later, even for an uninterrupted stream to the same
key. It uses one physical RAM read port and one write port, with no stalls,
reordering, retries, or same-row read/write dependency.

## Formal specification

A request at cycle t names a key k and an unsigned amount x. If the newest
logical balance s for k satisfies x ≤ s, return true and replace s by
s − x. Otherwise return false and leave the balance unchanged. Other
keys are unchanged. The response at t+2 must match this sequential rule
for every initial memory and every finite prefix of every input stream.
Balance and amount widths are fixed but need not match in the abstract
contract; the evaluated core uses 64-bit balances and amounts, and 13-bit
keys. The single-clock interface assumes an always-ready output. An accepted
zero leaves the row unchanged and never
issues a physical write.

The [two-clock refinement](research/single-slot.md) gives the forwarding
invariant. The [Lean laws](research/Contract.lean) establish abstract
replay, the complemented arithmetic, and the equivalence of choosing the
prestate before or after arithmetic. [RTL induction and placed-cone
checks](fpga/README.md#what-the-checks-establish) are separate evidence.

## Reproduce

With Lean 4.27.0 and the pinned OCaml and FPGA toolchains available:

~~~sh
./reproduce.sh /absolute/path/to/oss-cad-suite/bin /absolute/path/to/new-run
~~~

This checks Lean, runs the existing W64 and odd-width traces on the
adopted SystemVerilog, routes it, and runs the RTL induction and placed
checks. [Hardcaml](fpga/README.md#review-reproduction) supplies the W64
arithmetic reference for both the trace and the placed check. It does not
supply the routed production core. The review run defaults to seed 6;
the comparison kits below specify their own full seed lists.

## ECP5 results

The evaluated core holds 8,192 unsigned 64-bit balances in 32 embedded RAM
blocks. It uses 117 logic LUT4s and 154 carry-mode halves (271 packed
COMB), 449 fabric FFs, and no DSPs.

| Evidence | Result |
| --- | --- |
| [Adopted placement, 36 seeds](fpga/measurements/README.md) | 185.24 MHz median; 10.797 ns two-clock response and 185.24 M updates/s |
| [Forwarding order, six matched holdouts](fpga/evaluation/forwarding-order/README.md) | Compared with selecting the same forwarded state before the update: 158.607→183.443 MHz median (+15.66%, 6/6) |

Both are whole-design out-of-context post-route estimates for ECP5-25
−6. They are separate experiments, not board measurements or isolated
feedback-delay bounds. The [interlock model](fpga/evaluation/interlock-model/README.md)
is a wait-time comparison, not a physically matched alternative.

## Research objective

Reduce the state-dependent work on the feedback path without dropping the
sequential guarantee. Compare the same forwarding, width, memory ports,
clock target, and capacity. Report frequency, latency, throughput, and area;
adding output delay by itself is not an improvement.
