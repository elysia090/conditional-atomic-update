# Two-clock refinement

This argument connects the [sequential contract](../README.md#formal-specification)
to the [ECP5 implementation](../fpga/README.md).

Let a request be accepted at edge i. A logical successful debit changes
the balance at that request's sequence position, while the physical RAM
write (if any) occurs at edge i+3. The physical representation is
H = 2^W − 1 − balance. Hence a requested debit x succeeds exactly when
H + x has no unsigned carry out. On success, H + x is the new physical
value; on failure the physical row is unchanged. Zero succeeds but does
not need to write.

| Edge | Work for request i |
| --- | --- |
| i | Latch the key and amount; sample RAM unless an accepted request i−3 for this key already supplies the exact same-or-newer value. |
| i+1 | Use registered RAM or the carried i−3 value. Record whether an accepted i−2 for this key supersedes that value. The latest accepted i−1 value is also available in the forward register for the next step. |
| i+2 | Evaluate cold/older and latest operands through independent carries. Use the latest only when the immediately preceding accepted slot has the same key. Register its qualified result and selected data. |
| i+3 | Write the registered value only if the request was valid, successful, and nonzero. |

Immediately before the read at i, the RAM contains effects through i−4
for this key. The absolute snapshot from i−3 supersedes that read
exactly when i−3 was accepted for the same key. This includes accepted
zero: the snapshot is valid but no physical writer is created. Later
matching accepted snapshots from i−2 and i−1 override in time order.
A rejected or invalid request never supplies an effect. The selected
operand is therefore the prestate of request i, regardless of how many
consecutive requests use the same key.

The oldest-match suppression also excludes simultaneous physical
same-row read/write: every physical write is a subset of the matching
accepted snapshots for which the read is suppressed. For a bubble,
unused forward flags and values are not observations. A bubble cannot
produce a valid result or a physical write. The register preload input
must select both response and state from the same branch; checks inspect
the physical selection pins rather than taking this from RTL syntax.

The full-width induction chooses an arbitrary watched key. Its initial
value is arbitrary, the unrelated RAM outputs are overapproximated by
unconstrained values, and after the initial reset the request stream is
arbitrary. Invariants connect the watched physical row and its pending
effects to the sequential prestate, the response at i+2 and the actual
write at i+3. Provable for every watched key, this yields the full
memory result; no stream bound or limited key subset is assumed. This is
a proof of the RTL/memory-interface model, not of silicon timing or
arbitrary midstream reset semantics. The [FPGA checks](../fpga/README.md#what-the-checks-establish) separately
verify the placed RAM guard and branch selection under the ECP5 models,
and verify the serialized register settings.

The [Lean contract](Contract.lean) proves abstract update and forwarding
properties. Run `lean research/Contract.lean` from the repository root
with Lean 4. The FPGA induction uses the instrumented production RTL
and is a separate check.
