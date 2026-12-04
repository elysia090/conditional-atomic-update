# Two-clock refinement

The logical prestate of the next request is **RAM with the pending
accepted absolute snapshots applied in order**. For a particular key,
that is just the newest matching snapshot, or the RAM row if none
match. [Lean](Contract.lean) proves this replay rule. A rejected request
or a bubble is not a snapshot. An accepted zero supplies the unchanged
snapshot but does not write.

For W-bit balances the stored word is H = 2^W − 1 − balance. Adding x to H
without carry is equivalent to balance ≥ x, and the low sum is the next
stored word on success. On reject the modular sum may be captured
internally, but it must not be forwarded or written.

| Edge | Work for request i |
| --- | --- |
| i | Sample RAM unless the accepted i−3 request has the same key. In that case suppress the read and save its exact canonical snapshot instead. |
| i+1 | Use registered RAM or the saved i−3 word, overridden if the accepted i−2 request matches. This gives the cold operand. |
| i+2 | Select the latest operand only if i−1 accepted and matched. Both candidate sums can start independently; the same final select captures both the result and its matching state. |
| i+3 | Write only an accepted nonzero update. |

RAM before edge i contains effects through i−4. Applying i−3, i−2, and
i−1 gives the prestate for i by the invariant, including arbitrarily
long same-key chains. Every physical writer is among the matched
accepted snapshots that suppress the read. No exact value is needed
from RAM on a suppressed read, and a bubble cannot emit a result or
change state.

## Evidence boundary

- **Lean** proves the abstract arithmetic, replay, and choice of the same
  prestate before or after arithmetic. It does not verify register timing.
- **RTL induction** instruments the adopted file to track one arbitrary
  key, keeps its initial word arbitrary, and permits arbitrary values
  from unrelated rows. It checks the response and write edges, the
  pending state, and the port obligations for arbitrary post-reset
  streams. It does not prove arbitrary midstream reset.
- **Placed checks** run the selected actual RAM guard and 65 state/result
  FF cones against the same-state prestate rule under ECP5 primitive
  models. The separate bitstream check verifies serialized FF settings.
  This is not whole-device equivalence or a silicon timing claim.

See [reproduction](../fpga/README.md#review-reproduction) to run these
checks with the generated Hardcaml arithmetic reference.
