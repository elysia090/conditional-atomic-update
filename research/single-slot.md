# Single-slot refinement with fused carry

Each input slot has a validity bit. A valid request compares its amount
with the current unsigned balance at its key and returns whether the
comparison succeeds. Only a successful positive amount creates a
write record. A valid zero amount succeeds with no read and no write.
An invalid slot produces neither a response nor an effect.

## Clock schedule

Let a request be accepted at edge i. A successful positive record j
is logically published at j+4 and physically written at j+5. Records
never reorder. Older disabled records do not modify memory.

| Edge relative to i | Work |
| ---: | --- |
| 0 | Latch the request and begin delaying the key-age comparisons. |
| 1 | Issue its RAM read, unless invalid, zero, or colliding. Capture the in-edge write for the collision case. |
| 2 | The RAM's output register receives the sample. Record whether either of the first two older writes overrides it. |
| 3 | Latch the latest of the raw sample and the three covered older writes. |
| 4 | Select the just-published matching write if present; subtract and publish this slot's result and optional write record. |
| 5 | Write the successful positive record to RAM. |

The read launched at i+1 samples memory with records through i−5
already applied. Record i−4 may be written on the same edge. If it
matches, suppress the physical read and cover its value with that
same record. Record i−3 is available to override at i+2; i−2 at i+3;
i−1 is selected at i+4 before subtracting. The key comparisons compare
against those exact record identities, 4, 3, 2 and 1 slots earlier.
Each later matching record takes precedence. A suppressed or corrupt
sample cannot be used since its matching override is already in the
suffix. The base thus decodes to the sequential balance immediately
before i. Applying the update establishes the invariant for the next
request, including arbitrarily many repeated keys. The implementation
allows a reset only at startup or at a quiescent boundary.

## Fusing the word selection into the carry cells

For each bit let t be the amount bit, r the unforwarded balance bit,
v the forwarded bit, and h the shared selection flag. Set
s=(h ? v : r) and P=s XOR NOT t. Input carry starts at one, so ordinary
two's-complement subtraction uses output P XOR carry. When P=1 the
carry propagates; when P=0 the two addend bits agree and the outgoing
carry is NOT t. In a CCU2C half, map A=t, B=v, C=r, D=h and use
INIT=0x99a5: the LUT4 produces P and its low LUT2 produces NOT t.
The two LUT outputs have exactly the required relationship, so there
is no preceding word-wide select. An odd-width padding bit has both
uncomplemented operands zero and propagates the final carry.

An unsuccessful subtraction may produce an arbitrary candidate word
in the record data register, but its validity is false. No read
forwarding or memory write uses that candidate. Registering the
selection flag together with the previous effect lets the next
subtract use the already known key match without another data mux.

## Proof and physical boundary

[Contract.lean](Contract.lean) checks state observability, timed
encoding injectivity and the latest-write lemma. The schedule above
links those lemmas to the four-edge RTL; Lean is not an RTL equivalence
checker here. A bank with arbitrary 64-bit balances needs at least
524,288 bits of state information. At a backlogged cut, four pending
responses can coexist with nearly all banks: fix one key below its
maximum, and use 0 or the maximum amount to choose each pending bit
without changing state. The rounded information floor is then
524,292 bits, counting storage anywhere in the machine. Neither
bound is an FPGA gate or frequency lower bound.

Timing comparisons include input staging, forwarding, carry, output,
RAM writes and all competing paths. No removed logic is kept as a
fallback. Past designs remain only as measurements and Git history.
See [the mapped and routed evidence](../fpga/README.md).
