# ECP5 implementation

The sole synthesized core is
[`ca_conditional_update_l2`](rtl/conditional-update.sv). The tested
W64/A13 configuration uses 32 physical 8192×2 embedded RAM blocks for
8,192 independent balances. Port A writes and port B reads; both use
NORMAL mode. The [two-clock refinement](../research/single-slot.md)
explains the request schedule, the complemented RAM representation and
same-address read suppression, including accepted zero debits.

## Review map

| Area | Start here |
| --- | --- |
| Core and producer | [Production RTL](rtl/conditional-update.sv) and [registered ingress](test/registered-ingress.sv). The producer's register is outside the core's two response clocks and is included in STA. |
| [ECP5 RAM and placement](ecp5/) | [OUTREG packing](ecp5/pack-oreg.py) moves exactly 64 read FFs into the EBR output registers. The [floorplan](ecp5/floorplan.json) fixes the RAM and arithmetic cells. The [memory guide, appendix A.4](https://www.latticesemi.com/view_document?document_id=50466) does not specify READBEFOREWRITE at width 2. |
| Functional and physical checks | [Test benches](test/), [formal checks](formal/), and [what the checks establish](#what-the-checks-establish). |
| Timing and area | [Post-route evidence](#post-route-evidence). |

## Reproduce

Use OSS CAD Suite 2026-12-01 for Linux x86-64 (archive SHA-256
`0c8a46ef2026f4672916534f2c417c55eb378988ad5961bb01b9c09ff7c1bb93`),
with Yosys 0.71+164 and nextpnr-ecp5 0.11.1-144-g2b232794. From the
repository root:

```sh
OSS_CAD_BIN=/absolute/path/to/oss-cad-suite/bin
RUN=/absolute/path/to/new-work-directory
fpga/run.sh "$OSS_CAD_BIN" "$RUN"
fpga/verify.sh "$OSS_CAD_BIN" "$RUN"
```

[`run.sh`](run.sh) creates `RUN`, runs the simulation and writes the
packed netlist and per-seed nextpnr outputs. [`verify.sh`](verify.sh)
creates `RUN/verify`. Both scripts default to seeds 1–12. If overriding
`SEEDS`, use the same seed list for both runs. The first verified route
is reused for mutation checks. The separate bitstream check always
routes its own seed 1. The [placement report](measurements/README.md#repeat-the-comparison)
defines the full matched seed list.

### Custom initial balances

Pass an image as the third argument to `run.sh` to initialize all 8,192
keys. The file contains one unsigned balance per line (16 hexadecimal
digits), in key order. The script derives the complemented RAM image.
Without an image the balance at key `k` is `15 + 3*k`.

Use a fresh `RUN` from the repository root, with the same `OSS_CAD_BIN`
as above. This checks the packed initialization bits and separately
exercises a core initialized from the file without poking RAM:

```sh
IMAGE=/absolute/path/to/balances.hex
RUN=/absolute/path/to/new-image-work-directory
REPO=$(pwd)
fpga/run.sh "$OSS_CAD_BIN" "$RUN" "$IMAGE"
python3 fpga/test/check-image.py "$RUN/packed.json" "$IMAGE"
(
  cd "$RUN"
  cp "$IMAGE" balances.mem
  lib="$OSS_CAD_BIN/../share/yosys/ecp5"
  "$OSS_CAD_BIN/iverilog" -g2012 -DCA_INIT_MEM -I"$lib" \
    -s tb_initial_image -o sim-image "$lib/cells_sim.v" stripe.sv \
    "$REPO/fpga/test/tb-initial-image.sv"
  "$OSS_CAD_BIN/vvp" sim-image
)
```

## What the checks establish

| Check | Evidence and scope |
| --- | --- |
| [Cycle simulation](test/tb-conditional-update.sv) | Compares ordered results, physical port activity and every drained row against a sequential oracle. A deliberately poisoned collision model is a simulation control. Both W64/A13 and W9/A4 run 20,332 slots (19,665 valid). W64 observes 4,924 writes, no zero writes and 16,511 reads, including 870 reads avoided by an accepted zero snapshot. These are activity counts, not power measurements. |
| [Custom image](test/check-image.py) and [no-poke simulation](test/tb-initial-image.sv) | Check all 524,288 live packed initialization bits and use that same logical image to exercise each key's initial balance. |
| [RTL induction](formal/proof.sby) | Applies the [proof instrumentation patch](formal/watch-row.patch) to the production RTL without fuzzy matching. An arbitrary watched key, arbitrary initial row and arbitrary post-reset stream suffice for unbounded refinement. |
| [Placed cones](formal/check-routed.py) | Uses ECP5 models to check the placed addresses/enables and 65 native preload FFs (64 state, one answer). It must reject mutations of the preload mode, the hot data input and the read guard. |
| [Serialized configuration](formal/check-bitstream.py) | Packages and unpacks a separate non-OOC bitstream with the same floorplan and checks the recorded FF settings. It uses unconstrained package I/O and is not for programming a board. |

The RTL proof and physical checks do not establish silicon timing.

## Post-route evidence

See the [placement report and raw CSV](measurements/README.md) for the
36 paired routes, device and timing model, regressions, and resource
counts. The comparisons are post-route static estimates, not board
measurements or a hardware frequency guarantee.
