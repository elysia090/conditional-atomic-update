# Two-clock conditional updater on ECP5

The sole synthesized implementation is `ca_conditional_update_l2`.
It accepts one request per clock and returns the result after two rising
edges. The tested configuration stores 8,192 independent 64-bit balances
in 32 physical 8192×2 EBRs, one read port and one write port. Same-address
physical read/write is forbidden, including under uninterrupted same-key
traffic. Accepted zero debits never write; their unchanged values can
supply forwarding or suppress a later redundant read.

## Reproduce

Use OSS CAD Suite 2026-12-01 for Linux x86-64 (SHA-256
`0c8a46ef2026f4672916534f2c417c55eb378988ad5961bb01b9c09ff7c1bb93`),
Yosys 0.71+164 and nextpnr-ecp5 0.11.1-144-g2b232794:

    fpga/run.sh /path/to/oss-cad-suite/bin /path/to/new-work-directory
    fpga/verify.sh /path/to/oss-cad-suite/bin /path/to/completed-work-directory
    lean research/Contract.lean

The optional third argument to `run.sh` is a file with exactly 8,192
ordinary unsigned balances, one line of 16 hex digits per key. The
physical RAM image is their bitwise complement, not a new input format.
Without a file the ordinary balance at key k is 15 + 3k. Keep the
registered-ingress harness when comparing timing. For a build using a
custom image, `python3 fpga/test/check-image.py RUN/packed.json IMAGE`
checks all 524,288 live initialization bits against the original balances. `SEEDS` may select a
subset for iteration; the reported experiment uses seeds 1–12, and those
are the default for both scripts.

Simulation compares each request against a sequential oracle, observes
the physical port sequence (including a simulation-only poisoned
collision model), and compares every row after draining. The additional plain production
image test initializes from the file alone, without poking memory. W64/A13 and
W9/A4 each cover 20,332 slots and 19,665 valid requests. The W64 run has
4,924 physical writes, no zero writes, and 16,511 reads; 870 same-key
reads are suppressed solely because the accepted zero already supplies
the correct snapshot. No power savings were measured.

The synthesis check moves exactly 64 read FFs into the 32 EBR OUTREG
positions and leaves both width-2 ports in NORMAL mode. Port A writes;
port B reads. The [memory guide, appendix A.4](https://www.latticesemi.com/view_document?document_id=50466)
restricts READBEFOREWRITE to other widths. The offline bitstream
experiment is not for programming a board.

## Post-route evidence

ECP5-25/CABGA381, speed grade −6, OOC, 250 MHz constraint, with the same
registered ingress as the previous three-clock reference. No timing
exception hides a producer or writeback path.

| Design | Seeds | Fmax by seed (MHz) | Median MHz | Cycles / median ns | Packed COMB | FF | EBR |
| --- | --- | --- | ---: | ---: | ---: | ---: | ---: |
| Two-clock | 1–6 | 179.37 / 181.46 / 182.92 / 176.62 / 176.46 / 182.48 | 180.41 | 2 / 11.086 | 271 | 449 | 32 |
| Previous three-clock (`0c61d7e`) | 1–6 | 170.68 / 172.15 / 167.98 / 163.21 / 167.20 / 168.58 | 168.28 | 3 / 17.83 | 335 | 592 | 32 |
| Two-clock | 7–12 | 182.48 / 181.39 / 181.39 / 182.98 / 184.47 / 181.09 | 181.94 | 2 / 10.993 | 271 | 449 | 32 |
| Previous three-clock (`0c61d7e`) | 7–12 | 172.21 / 163.93 / 169.72 / 169.38 / 157.60 / 170.42 | 169.55 | 3 / 17.69 | 335 | 592 | 32 |

The aggregate median is 181.42 MHz (11.024 ns); 5/12 seeds meet 11 ns
and the fastest is 10.842 ns. Throughput improved in all 12 matched
seeds, with the same EBR count and no DSP. Five critical paths terminate
at the cold DI input of a result/data register and seven at a hot M
input; none terminate at the EBR read enable. The figures are modelled
post-route timing, not board measurements or 200/250 MHz sign-off.

`verify.sh` checks the actual placed control and capture cones on all 12
routes with the ECP5 cell models, including all RAM enables/addresses
and 65 native preload FFs. Mutating the preload mode, its hot data, or
read gating must fail the corresponding check. A separate arbitrary-row
k-induction uses the production RTL, and an offline pack/unpack verifies
the encoded FF modes. See the [refinement argument](../research/single-slot.md).
