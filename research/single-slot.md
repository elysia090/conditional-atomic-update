# Three-clock single-slot refinement

Each valid request compares its amount with the current unsigned
balance. A successful positive debit creates an optional write record.
A valid zero amount succeeds, may read, and never writes. Invalid slots
make no response or effect. Reset is a startup or quiescent operation,
not an in-flight abort.

| Age | Work for request i |
| ---: | --- |
| 0 | Accept key and amount, launch the RAM read. If the simultaneous i−4 write matches, suppress the physical read and remember that record. |
| 1 | The RAM output register receives the sample. The i−3 record overrides the i−4 record if its key matches. |
| 2 | Capture the latest of the sample and the overrides, including i−2. Register whether the newly published i−1 record matches this key. |
| 3 | Select that matching latest record inside the carry cells, subtract, and publish this slot's response and optional write record. |
| 4 | Write the valid positive record to RAM. |

Immediately before the request's read at age zero, all records
through i−5 have physically landed. The simultaneous i−4 record is
either disjoint or available for forwarding at that exact edge.
Subsequent matching versions overwrite this sample in increasing
age order. The i−1 record publishes at i+2 and is ready after that
edge; the final selection is available throughout the arithmetic
interval leading to age three. Induction on requests gives the same
logical state and result as the sequential specification, indefinitely
for either repeated or interleaved keys. The next update never consumes
a failed candidate word: its record validity remains false.

## Fused data select and subtract

For each bit let t be the amount bit, r be the regular input bit,
v be the forwarded bit, and h be the registered selection. Set
s=(h ? v : r), P=s XOR NOT t, carry-in=1 at the bottom. The output
is P XOR carry. When P=1 the carry propagates; when P=0 the two
addend bits agree and the outgoing carry is NOT t. In a CCU2C half,
map A=t, B=v, C=r, D=h with INIT=0x99a5. The LUT4 produces P and
the built-in LUT2 produces NOT t, fusing the word select with the
carry cell rather than inserting an external 64-bit multiplexer.
Odd-width padding has zero amount and balance and propagates the
final carry. The carry is the no-borrow result.

[Contract.lean](Contract.lean) proves observability, timed encoding
injectivity and the latest-write lemma. The schedule above is the
refinement argument linking these to RTL; the RTL itself is not a
Lean equivalence theorem. Arbitrary W64/K8192 initialization needs
524,288 bits of state information. With three valid pending results
at a busy cut, use amount 0 or maximum on one nonmaximum row to
independently choose the unreported bits without changing memory.
The integer information floor there is 524,291 bits. Neither bound
is a LUT, BRAM, or routed-delay lower bound.

See [the route and verification report](../fpga/README.md) for
trade-offs and exact timings.
