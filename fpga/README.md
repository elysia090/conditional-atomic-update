# ECP5 implementation

[Hardcaml](hardcaml/src/design.ml) is the production circuit. It holds
8,192 unsigned 64-bit balances using 32 width-2 DP16KD planes, one
logical 1R1W memory, port A write and port B OUTREG read. Both use
NORMAL; no same-row read/write result is assumed. The producer
registers are timed but outside the two core response clocks. See
the [schedule and invariant](../research/single-slot.md).

| Responsibility | Source |
| --- | --- |
| Stage schedule and choice of arithmetic order | [design.ml](hardcaml/src/design.ml) |
| Cell truth tables, output registers and image packing | [ecp5.ml](hardcaml/src/ecp5.ml) |
| Explicit placements and adjacent carry guards | [floorplan.json](ecp5/floorplan.json), [prepare.py](ecp5/prepare.py) |
| Independent transition and all-prefix proof | [contract.ml](hardcaml/proof/contract.ml), [watched_row.ml](hardcaml/proof/watched_row.ml), [verify-transition.py](formal/verify-transition.py) |
| Model and full-row traffic checks | [test-pipeline.cpp](test/test-pipeline.cpp), [check-image.py](test/check-image.py) |
| Timing and serialized metadata | [audit-timing.py](formal/audit-timing.py), [check-bitstream.py](formal/check-bitstream.py) |

## Run outputs

Use the [root entry](../README.md#reproduce). The OSS CAD archive
oss-cad-suite-linux-x64-20261201.tgz has SHA-256
0c8a46ef2026f4672916534f2c417c55eb378988ad5961bb01b9c09ff7c1bb93.
It contains Yosys 0.71+164 and nextpnr-ecp5 0.11.1-144-g2b232794.
No project-specific generated file or external checkout is required.

- **trace.log, image-trace.log:** exact emitted RTL with a model of the
  native RAM ports and initializer. Check 20,225 traffic/reset slots,
  24,582 no-poke slots and every final row. All 524,288 packed INIT bits
  used by the circuit are also checked directly.
- **proof/:** compare 449 FF transitions, 960 dynamic physical RAM pins
  and both outputs for each netlist. Reject wrong preload mode, hot data
  pin and read guard. SBY/Bitwuzla proves the watched invariant by
  k-induction, including warm reset.
- **seed6.report.json:** default review route, 186.706 MHz and a 5.356 ns
  clock in the pinned OOC model, 263 packed COMB, 449 FF, 32 EBR, no DSPs.
  The audit includes 1,461 synchronous endpoints, +547 ps minimum
  modeled hold, and 83 direct external OOC exclusions. The 250 MHz
  constraint is a routing target, not a passing claim.
- **bitstream/:** separate ordinary unconstrained-I/O route, package and
  decode. Checks 65/65 preload registers and 32/32 EBR modes and INIT.
  Both configs re-pack byte-exactly. This bitstream is not for flashing.

Set SEEDS to a space-separated list to check more routes. Supply a
third argument to initialize from 8,192 unsigned 16-digit hexadecimal
rows in key order. The default balance at key k is 15+3k. The no-poke
test does not replace any RAM row during initialization.

The [comparisons](evaluation/forwarding-order/README.md) are separate
from the default review seed. Reported speeds are post-route static
model estimates, not board measurements.
