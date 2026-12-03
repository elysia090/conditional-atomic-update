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
Placement groups the same EBRs in the right half near the read-enable cone.
The previous layout used additional fixed LUT placements tied to the old
logic; the new layout uses the same EBR locations and logic regions but
does not bind obsolete LUT names.

## Read admission and forwarding

For a valid request outside reset, a suppressed read means precisely
that an older write to the same row is being committed. The EBR read
enable and the saved forwarding decision use that same Boolean. On an
invalid slot the forwarding value is unobservable: that slot can neither
return a valid response nor publish a write. The normal read, physical
write, and zero-amount activity are unchanged.

For the 13-bit key, the read-enable expression is factored into three
LUT4 levels: seven two-bit equality checks (one zero-padded), two
reductions, and a final gate that applies read validity and reset.
The write-valid bit enters one reduction, not a separate serial stage.
The physical two-port same-row guard remains mandatory.

## Post-route evidence

ECP5-25/CABGA381, speed grade −6, W64/K8192, one clock, out of context,
250 MHz constraint. These are routed-model numbers, not a board
measurement or a clock-pulse-width sign-off.

| Build | Seeds | MHz by seed | Median MHz | Response (cycles / median ns) | LUT4 | Packed COMB | FF | EBR | DSP |
| --- | --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Shared-decision L3 | 1–6 | 170.68 / 172.15 / 167.98 / 163.21 / 167.20 / 168.58 | 168.28 | 3 / 17.83 | 267 | 335 | 592 | 32 | 0 |
| Previous L3 (`cf641f3`) | 1–6 | 163.83 / 165.32 / 155.93 / 150.85 / 148.68 / 162.87 | 159.40 | 3 / 18.82 | 277 | 345 | 592 | 32 | 0 |
| Shared-decision L3 | 7–12 | 172.21 / 163.93 / 169.72 / 169.38 / 157.60 / 170.42 | 169.55 | 3 / 17.69 | 267 | 335 | 592 | 32 | 0 |
| Previous L3 (`cf641f3`) | 7–12 | 158.00 / 154.32 / 157.41 / 160.28 / 158.15 / 158.00 | 158.00 | 3 / 18.99 | 277 | 345 | 592 | 32 | 0 |

The new design wins on each of the 12 matched seeds, with no extra
cycles, read/write operations, or storage. Eight of its 12 worst paths
end on the EBR read enable, compared with all 12 for the predecessor.
No seed meets 250 MHz. Historical RTL is not shipped.

To reproduce seeds 7–12 after the standard run, from its work directory
use the same packed design and absolute placement script path:

    for seed in 7 8 9 10 11 12; do
        "$BIN/nextpnr-ecp5" --25k --package CABGA381 --speed 6 --freq 250 \
            --out-of-context --timing-allow-fail --seed "$seed" --json packed.json \
            --pre-place "$FPGA/place.py" --report "seed$seed.report.json" \
            >"seed$seed.log" 2>&1
    done

Here `BIN` is the suite's `bin` directory and `FPGA` is the checkout's
`fpga` directory, both specified as absolute paths.
