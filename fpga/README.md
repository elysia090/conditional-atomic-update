# Banked residue RTL on ECP5

This is the sole executable architecture in the repository. The
[refinement argument](../research/residue8.md) describes its 1R1W protocol,
the exact role of the borrow tags, and the limits of the lower bounds.

At W=64, K=8,192, the state is 8 stripes of 9 bits per key. Four depth
banks contain eight 2048×9 DP16KD each. Each stripe stores the local
eight-bit difference and incoming one-bit borrow. The write path
selects a whole encoded packet; the next read stage consumes the
encoding directly. One logical read and one write at most can be
issued per edge. Same-key pairs use a single read; a conflicting
read is suppressed and its value is forwarded in program order.

## Reproduce

Use OSS CAD Suite 2026-12-01 for Linux x86-64 (SHA-256
`0c8a46ef2026f4672916534f2c417c55eb378988ad5961bb01b9c09ff7c1bb93`),
Yosys 0.71+164 and nextpnr-ecp5 0.11.1-144-g2b232794:

    fpga/run.sh /path/to/oss-cad-suite/bin /path/to/new-work-directory
    lean research/Residue8.lean

The runner checks the single RTL against an independent sequential
scoreboard with and without read suppression at K=256 and K=8,192.
Each run checked 3,969 ordered responses at exactly seven edges,
2,113 decoded pair entries, and every drained row. At K=8,192,
the deliberately corrupting test arm produced 36 hostile reads;
the physical suppression configuration encountered the same 36
overlaps but read none of those cells. The synthesizable default
uses suppression. The testbench can inject arbitrary initial words;
the current FPGA image uses a deterministic power-up pattern.

The runner then synthesizes the W64/K8192 timeout-free design. The
guarded netlist pass moves exactly 288 clock-equivalent always-enabled
FFs into the 32 read-only B-side EBR output registers. It rejects a
different shape or output use. This pass changes physical register
placement, not the logical number of edges; it does not claim a proof
of the vendor timing model.

## Post-route findings

ECP5-25/CABGA381, speed grade −6, out of context, 250 MHz constraint:
**101.05 / 104.47 / 99.36 MHz** (seeds 1–3; median 101.05).
Mapped counts: 3,340 LUT4, 3,806 packed TRELLIS_COMB sites,
1,474 FF, 32 DP16KD (all B-side OUTREG), 0 DSP.
These are circuit tool reports, not a board measurement or a
250 MHz timing closure.

The reported limiting paths begin at a stripe propagate register
and end at a captured stripe/state word. Routing alone accounts
for 7.06–7.23 ns on those paths; a change only to RAM mode, or only
to a local gate count, does not remove that feedback path.
