# Two-clock refinement

For any key, the logical prestate is the RAM row with pending accepted
absolute snapshots applied in chronological order. It is therefore the
newest matching snapshot, or the RAM row if none match. A rejected
operation or a bubble is not a snapshot. Accepted zero provides the
exact unchanged snapshot but does not write.

For W-bit balance s store H = 2^W − 1 − s. One widened H+x gives the
decision (no overflow) and the next low word on success. A speculative
low word on rejection may be captured but is never forwarded or
written. The two lanes evaluate this same function independently.
Select the matching result and low word together.

| Edge | Work for request i |
| --- | --- |
| i | Sample RAM. If accepted i−3 has the same key, suppress the read and save its exact word instead. |
| i+1 | The registered read or saved i−3 word is the backing operand. Override it with accepted matching i−2 to obtain the cold operand. |
| i+2 | If accepted i−1 matches, select its result; otherwise select the cold result. Capture the decision and word from the same lane. |
| i+3 | Write only an accepted nonzero debit. |

RAM before edge i contains writes through i−4. Replaying the three
pending snapshots gives the correct prestate for i, regardless of
the length of a same-key streak. Every possible physical writer is an
accepted snapshot, so the same-row read is suppressed.

## Requirements and choices

- The contract forces the newest visible balance, the two-clock
  decision and a read/write schedule safe for the selected RAM mode.
  It does not choose a memory representation, carry cell or placement.
- In the chosen carry half a sum with zero carry forces
  P = amount_bit xor selected_bit. On the !P cofactor the generate
  value is forced; the other generate entries are unobservable.
  [NativeCells.lean](NativeCells.lean) checks these facts and the
  resulting INIT for the chosen pins. Commuting the selector with the
  update is legal ([Contract.lean](Contract.lean)); doing so is the
  proposed physical construction, not the only correct circuit.
- The native preload FF permits late selection without adding an edge.
  The cold word arrives through adjacent carry DI; the other lane
  enters M. Compare legal placements by the maximum complete clock
  path, including launch, routing, logic and capture.

## Evidence chain

[Contract.lean](Contract.lean) proves arithmetic and forwarding.
[The independent transition](../fpga/hardcaml/proof/contract.ml)
uses ordinary Hardcaml operations, not native gates. An exact miter
binds its outputs to every mapped and routed native FF next-state
bit, live RAM pin and external flag. The
[watched-row checker](../fpga/hardcaml/proof/watched_row.ml) proves
refinement of the same transition by temporal induction: arbitrary
watched key, arbitrary initial word, arbitrary other reads and
arbitrary reset epochs. This covers every finite prefix under the
memory model. It does not prove physical timing or model board clocks.

[Placement.lean](Placement.lean) proves a deterministic choice on a
finite menu of legal routed witnesses: minimize period, then PIP
count, then an injective placement rank. Its exact examples check
that convention. A unique timing optimum on the whole device would
additionally need a complete legal domain, a feasible witness and
exclusion of both faster and equal-time inequivalent placements.
The finite menu is not assumed complete.
