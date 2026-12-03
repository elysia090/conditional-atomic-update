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
subset for iteration. Both scripts default to seeds 1–12. To repeat the
36-seed comparison below, export `SEEDS="$(seq 1 36 | xargs)"` before
running them. The control is commit `2ef191a` with its own floorplan.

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

Target: ECP5-25/CABGA381, speed grade −6, OOC, 250 MHz constraint, same
registered producer and no timing exceptions. The two-clock arithmetic,
RAM image, ports and transaction schedule are unchanged from `2ef191a`.
The synthesized and packed input to nextpnr is byte-identical. Two
placement changes work together: the immediately preceding-state carry
chain sits at Y24 rather than Y27, across the Y25 EBR row from the cold
chain at Y26; 28 of the 32 two-bit EBRs exchange sites, assigned by their
read route to the cold chain and the remaining carry distance. A model
of single uncongested routes guided the assignment; it is not a bound
on the routed design. Moving only the hot row did not improve all
confirmation groups.

Both placements use 271 packed TRELLIS_COMB cells (117 logic LUT4s and
154 carry-mode halves), 449 fabric FFs, 32 EBRs and zero DSPs. With II=1,
the frequency in MHz is also the throughput in millions of updates/s.
Response is measured from core acceptance as two clock periods ($2000/f$
ns for frequency $f$ in MHz).

| Matched seeds | Previous median MHz | Revised median MHz | Revised response ns at median | Faster seeds |
| --- | ---: | ---: | ---: | ---: |
| 1–6 | 180.41 | 184.60 | 10.834 | 6/6 |
| 7–12 | 181.94 | 185.58 | 10.777 | 6/6 |
| 13–18 | 182.47 | 184.91 | 10.816 | 4/6 |
| 19–24 | 183.26 | 185.56 | 10.778 | 5/6 |
| 25–36 (fresh after freezing the combined layout) | 181.13 | 184.33 | 10.850 | 10/12 |
| **All 36** | **181.89** | **185.24** | **10.797** | **31/36** |

The sample minimum rose from 169.09 to 180.96 MHz and the 11 ns count
from 18 to 32 out of 36. Seeds 13, 17, 20, 30 and 34 regressed. The
fastest revised seed reached 187.34 MHz: neither 200 nor 250 MHz was
met. The earlier three-clock design (`0c61d7e`) had measured 168.28 MHz /
17.83 ns on seeds 1–6 and used 335 packed COMB and 592 FF.
[Per-seed reports](measurements/placement-pairs.csv) list both frequencies
and each worst path. On the revised layout 21/36 worst paths run from an
EBR output through the cold chain to the answer FF's DI; median routing
and logic along these paths are 1.402 and 2.980 ns. The other 15 end at
a hot M input (14 state, one answer), with medians of 1.941 and 2.980
ns. These components exclude clock-to-Q and setup; the final frequency
uses the whole path. These results model this target and are not board
measurements or a general lower bound.

All 36 revised routes passed the placed-cone checks in `verify.sh`
with the ECP5 cell models, including all RAM enables/addresses and 65
native preload FFs. Three deliberate mutations were rejected. A separate
arbitrary-row k-induction proves the production RTL for arbitrary stream
length. An ordinary non-OOC pack/unpack with this floorplan verified the
serialized FF configuration (not board I/O timing). See the
[refinement argument](../research/single-slot.md).
