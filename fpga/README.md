# Three-clock conditional updater on ECP5

The sole executable datapath is `ca_optional_debit_ccu_l3_read_valid`.
A response arrives three rising edges after core acceptance, and the
core can accept a request on every edge. At most one physical read
and one physical write issue per edge. A matching write suppresses an
overlapping physical read; its exact value is forwarded. Zero debits
never write. They now read when there is no collision, keeping the
amount-zero test off the RAM read-enable path.

## Reproduce

Use OSS CAD Suite 2026-12-01 for Linux x86-64 (SHA-256
`0c8a46ef2026f4672916534f2c417c55eb378988ad5961bb01b9c09ff7c1bb93`),
Yosys 0.71+164 and nextpnr-ecp5 0.11.1-144-g2b232794:

    fpga/run.sh /path/to/oss-cad-suite/bin /path/to/new-work-directory
    lean research/Contract.lean

The optional third argument is the physical initial image: 8,192 lines
of exactly 16 hex digits in key order. The default image is `15 + 3*key`.
The validation instead loads arbitrary patterned initial states and
checks 20,332 slots, all 19,665 valid responses and all final bank rows
at W64/K8192. There are 2,622 overlap opportunities, with exact
suppression in the physical configuration and deliberately poisoned
read values in a simulation-only arm. An odd-width W9/K16 run also
passes. The W64 regression performs 4,232 zero-amount reads and no
zero-amount writes; these are test counts, not power measurements.

The ingress test harness adds the same producer registers used for
the four-clock physical comparison. It times address, read enable
and competing feedback arcs, rather than treating the inputs as free.
The three core cycles are measured from the edge at which the already
registered producer presents the request to the core; the producer is
not a core stage. Resource counts include that test harness.

The audited packing script checks and moves 64 read FFs into 32
8192×2 DP16KD output registers and sets both x2 ports to NORMAL.
Port A is write-only and its output is unused; port B never writes.
With same-row conflicts suppressed, the mode change leaves all observed
values unchanged and the same six routed results were reproduced. The
[Lattice memory guide, A.4](https://www.latticesemi.com/view_document?document_id=50466)
lists NORMAL for all widths and limits READBEFOREWRITE to wider modes.
Placement groups those EBRs in the
right half, near the read-enable cone. The placement script binds
existing cells; it does not replicate any logic or alter the packed
netlist.

## Post-route evidence

ECP5-25/CABGA381, speed grade −6, W64/K8192, one clock, out of context,
250 MHz constraint. These are routed-model numbers, not a board
measurement or a clock-pulse-width sign-off.

| Build | MHz, matched seeds 1–6 | Median MHz | Result latency | Mapped LUT4 | Packed COMB | FF | EBR | DSP |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Three-clock updater | 163.83 / 165.32 / 155.93 / 150.85 / 148.68 / 162.87 | 159.40 | 18.82 ns | 277 | 345 | 592 | 32 | 0 |
| Historical four-clock control, same ingress | 159.87 / 157.93 / 155.55 / 167.87 / 156.94 / 164.69 | 158.90 | 25.17 ns | 268 | 336 | 678 | 32 | 0 |

The three-clock build has 86 fewer FFs and a shorter time to result.
It is not a strict all-resource Pareto win: mapped LUT4 rises, reads
of some zero requests are added, and the clock result varies by seed.
No seed meets 250 MHz. The limiting routed path remains the read-enable
path to the EBR. Historical implementations are not shipped.
