# Four-clock conditional updater on ECP5

Top: `ca_optional_debit_ccu`. The single datapath computes a conditional
debit and presents a response four rising edges after acceptance. It
makes at most one read and one write per clock. A successful positive
debit produces an optional write record; failures and zero debits do
not write. Zero debits also skip the read. Same-row physical read/write
collisions suppress the read and forward the matching write record.

## Reproduce

Use OSS CAD Suite 2026-12-01 for Linux x86-64 (SHA-256
`0c8a46ef2026f4672916534f2c417c55eb378988ad5961bb01b9c09ff7c1bb93`),
Yosys 0.71+164 and nextpnr-ecp5 0.11.1-144-g2b232794:

    fpga/run.sh /path/to/oss-cad-suite/bin /path/to/new-work-directory
    lean research/Contract.lean

The optional third argument is a complete initial image, exactly 8,192
rows of 16 hex digits, in key order. The default image is `15 + 3*key`.
Tests independently initialize the store and use the suite's ECP5
primitive simulation model. The supported synthesis configuration
suppresses overlaps. The test-only unsuppressed arm poisons read data
during overlaps to check that forwarding does not rely on either
memory collision convention.

Four simulations passed (K=256 and K=8,192, with and without suppression).
Each checks 3,976 responses against an independent sequential scoreboard,
with exactly four edges of latency. K=8,192 also checks 3,664 arithmetic
snapshots, all 8,192 drained rows, 69 collision opportunities, 312 zero
read skips, and a continuous 67-step matched-forwarding chain.

The audited packing step moves 64 unreset, always-enabled output FFs
into the read register of 32 × 8192×2 DP16KD. It checks pin modes and
all observable read-bit consumers before changing the netlist.

## Post-route evidence

ECP5-25/CABGA381, speed grade −6, W64/K8192, single domain, out of
context, target 250 MHz, seeds 1–3. These are tool-reported circuit
timings, not a board clock measurement or pulse-width sign-off.

| Build | Result latency | Seed Fmax (MHz) | Median MHz | Mapped LUT4 | Packed COMB | FF | EBR | DSP |
| --- | ---: | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Four-clock fused updater | 4 | 158.91 / 162.68 / 166.17 | 162.68 | 271 | 339 | 600 | 32 | 0 |

At the reported median clock, four cycles are approximately 24.6 ns;
II=1 would correspond to 162.7 million requests per second. None of the
routes met 250 MHz. All three limiting paths pass through the
same-key selection/subtract feedback. A circuit Fmax report does not
remove the separate EBR clock pulse-width check from the
[Project Trellis timing database](https://yosyshq.net/prjtrellis-db/ECP5/timing/cell_timing_6.html).

Historical reference points only: canonical Strip8 (L7) reported a
95.83 MHz median, 2,647 LUT4, 1,392 FF, 32 EBR; the grouped two-candidate
placement (L7) reported a 163.03 MHz median, 544 LUT4, 883 FF, 32 EBR.
Neither is an alternate path in this implementation.
