# Matched ECP5 experiment

This is the first RTL measurement vehicle, not an optimized implementation.
It compares the five-depth bitwise path with the four-depth grouped path.
Both accept a request every cycle without stall or replay, target the same
1R1W bank, and use the same input/amount pipeline and result timing.
The Python architecture witnesses remain separate.

## Reproduce

Use the official pinned OSS CAD Suite 2026-12-01 for Linux x86-64
(SHA-256 `0c8a46ef2026f4672916534f2c417c55eb378988ad5961bb01b9c09ff7c1bb93`).
The Linux reference used Yosys 0.71+164 and nextpnr-ecp5
0.11.1-144-g2b232794.

    fpga/run-ab.sh /path/to/oss-cad-suite/bin /path/to/new-work-directory

The runner first compares both RTL variants against direct sequential
updates, then places and routes both at each key count and seed.
Optional arguments select key counts and seeds, for example `"256" "1"`.
No FPGA is programmed. The simulation makes colliding read values
unknown and compares exact fixed-latency results and the fully drained
bank; it is not an unbounded formal equivalence proof of the RTL.

## First results

W=64, K=1,024/8,192, P=4, L=7 clocks, II=1. ECP5-25/CABGA381, speed
grade −6, out-of-context, 250 MHz target, matched seeds 1–3. All values
below are from post-route timing reports, not a physical-board
frequency measurement. The 8,192-key synthesis used identical initial
contents supplied via a hex file instead of Yosys unrolling the loop.

| Keys | Variant | Seed Fmax (MHz) | Median MHz | LUT4 | FF | EBR | DSP |
| ---: | --- | --- | ---: | ---: | ---: | ---: | ---: |
| 1,024 | Five-depth | 106.10 / 105.32 / 104.93 | 105.32 | 4,984 | 2,820 | 4 | 0 |
| 1,024 | Four-depth | 107.32 / 105.62 / 105.20 | 105.62 | 5,271 | 2,635 | 4 | 0 |
| 8,192 | Five-depth | 97.72 / 91.52 / 96.45 | 96.45 | 5,005 | 2,871 | 32 | 0 |
| 8,192 | Four-depth | 99.24 / 102.13 / 98.55 | 99.24 | 5,360 | 2,689 | 32 | 0 |

LUT4 is the synthesized LUT4 cell count (not all packed
`TRELLIS_COMB` sites); the remaining resource counts are post-route.
The four-depth variant trades more LUTs for fewer FFs. This experiment
does not establish a large clock advantage; neither arm meets 250 MHz
or the sub-1,000 LUT4/FF design goal.

In the 1,024-key four-depth run, seed 1's 9.32 ns worst path starts at
an unregistered EBR output; the timing model charges 5.83 ns for
clock-to-output and 3.02 ns for routing. A single exploratory netlist
probe that toggled the EBR output register (thus changing the
latency and invalidating functional equivalence) moved the worst
path to the write-side BRAM controls. It is not another benchmark
arm. A correct retiming must reschedule reads and preserve pending
logical writes before it is measured.

For the 8,192-key four-depth netlist, classifying LUTs by the first
sequential or BRAM endpoints of their output cones gives 3,276
for next-table forwarding/selection, 805 for raw read repair and
base leaves, 612 for the arithmetic cut, 286 for prep, 282 shared,
and 99 for BRAM/control/output. These are endpoint-use categories
after optimization, not source operator counts.
