# Conditional debit: a one-lane forwarding control

## Contract and what changes

Compare [224a6c5](https://github.com/elysia090/conditional-atomic-update/commit/224a6c5d78de78536261e8ab7db2bcdfbf3e9686) against a conventional **select full state, then update** pipeline. [Scotch, §5.3–5.4](https://vldb.org/pvldb/vol14/p281-kiefer.pdf#page=6) is an architectural precedent, not this comparator's code or a matched latency benchmark.

Both arms accept debit-only requests for 8,192 × 64-bit balances on every core clock (II=1), respond exactly two clocks later, in order, and make no same-key or finite-prefix-length assumption. Both use the exact same registered ingress, arbitrary initial-state specification, complemented physical word, 32 single-share x2 DP16KD planes (one physical 1R1W port pair, NORMAL and B OUTREG), read suppression, reset, physical write schedule and accepted-zero behavior. The producer is in the timing model but outside the two core response clocks. A reset aborts pending operations per the published circuit; it does not reinitialize committed RAM.

The conventional comparison keeps the same forwarding ages and qualifications. First choose older forwarded versus RAM, then give a valid accepted immediate predecessor priority. The last mux is folded into each ECP5 carry cell, so the hot operand does **not** pass through a gratuitous separate mux stage. Use one carry chain for both the new state and the overflow-derived acceptance, with its registered result directly captured. Do not duplicate the subtract, add an independent comparator, bubble same keys, or write rejected or zero updates. The adopted design instead computes separate cold and immediately preceding alternatives and chooses at native preload FF inputs. Neither arm supports release/credit return or simultaneous two operations in this benchmark.

## Development and held-out results

ECP5-25, CABGA381, −6, same OSS CAD Suite 2026-12-01, same timing-driven nextpnr OOC options, 250 MHz requested target, no timing exceptions, no bitstream generation or board. The comparator was given its own placement work: free; carry/answer/CE co-location against the adopted RAM layout; and a one-row-offset candidate with deterministic RAM-to-carry geometric assignment. Train exclusively at seeds 401/409/419. The three medians were 125.976, 159.668 and 156.961 MHz respectively. Freeze the best row26 layout before inspecting either arm's six held-out results. The mandatory 65 local D-capture FFs are placed with their parent carry cells in the two explicit geometries. The reference uses its existing published placement. This is a finite placement development budget for this baseline, not a claim of global optimization or symmetry with the reference's historical development.

| Held-out seed | Single lane, MHz | Adopted, MHz | Single lane, 2 clocks ns | Adopted, 2 clocks ns |
| ---: | ---: | ---: | ---: | ---: |
| 281 | 159.261 | 181.258 | 12.558 | 11.034 |
| 293 | 161.891 | 186.706 | 12.354 | 10.712 |
| 307 | 154.560 | 184.604 | 12.940 | 10.834 |
| 311 | 157.953 | 182.282 | 12.662 | 10.972 |
| 331 | 156.789 | 177.305 | 12.756 | 11.280 |
| 337 | 160.308 | 186.706 | 12.476 | 10.712 |
| **Median** | **158.607** | **183.443** | **12.610** | **10.903** |

Adopted is faster on 6/6 (+15.66% median estimated Fmax, −13.54% median two-clock wall response, no latency-cycle change). At II=1 those frequency numbers are also the modeled sustained million updates/s, independent of key distribution conditional on meeting that clock. They are not measured board throughput. Neither arm meets the 250 MHz routing target. Resource decomposition: single lane **190 logic LUT4 + 84 native carry halves = 274 packed COMB**; adopted **117 + 154 = 271**. Both have 449 fabric FF, 32 EBR, 0 DSP.

All six single-lane setup critical paths launch on EBR DOB, traverse the discrete older-versus-RAM mux LUT and then the single carry lane, and end at answer DI. Adopted global criticals are split: three fused cold EBR → answer DI and three hot **amount** FF → hot carry → state preload M. Example seed 307 is 6.470 vs 5.417 ns; the single lane pays 1.228 ns DOB→mux, 0.236 ns mux logic and 0.869 ns mux→carry, versus the adopted direct DOB→carry crossing at 1.209 ns. The two paths start from distinct bits at distinct placements; this is a diagnostic, not a ceteris-paribus allocation of the whole improvement. The adopted worst sample is 5.640 ns (hot amount launch). In particular, the OOC global gain does **not** measure the isolated immediate same-key feedback recurrence or prove every single-lane architecture slower.

## Validation and limitations

- Exact published source blobs and fixed tool binaries are checked before reproducing. Both arms pass independent sequential-oracle runs at W64/A13 and W9/A4, 20,332 slots each. In W64 this includes 2,284 physical collision opportunities, 4,828 accepted-zero operations, and complete comparisons of the drained 8,192-row state. Both arms independently verify all 524,288 live initialization bits and all 8,192 initial rows in no-poke simulation.
- W64 arbitrary watched-row k-induction of the conventional RTL passes for startup and independently with arbitrary subsequent reset; a different key's read is unconstrained. Source edit changes only arbitration/arithmetic/capture and not the scheduler, producer or RAM. Every held-out route in both arms passes a physical-data/answer/CE/write cone miter and separate pin-by-pin timing-age checks of the physical RAM addresses, arithmetic amounts, and top-level valid/reset. The control miter compares each actual routed RAM mode and INIT word with the exact reference and rejects mutations in sum, answer and read CE. It does not claim an all-net post-bitstream formal refinement: unlike production's separate bitstream metadata gate, this experiment compares the placed cones and exact reference image/ports.
- [Pinned nextpnr timing analysis](https://github.com/YosysHQ/nextpnr/blob/2b232794234460b7190afea2f6b5ccc167692471/common/kernel/timing.cc) exports per-sink minimum/maximum arrival. The audit requires exact equality between reported and independently enumerated same-clock physical sink sets (1,331 control, 1,461 adopted, including all 960 active RAM address/data/WE/CE pins each). It adds actual endpoint setup or subtracts actual maximum hold using the [pinned architecture pin mapping](https://github.com/YosysHQ/nextpnr/blob/2b232794234460b7190afea2f6b5ccc167692471/ecp5/arch.cc) and checked Trellis speed −6 timings. No reported synchronous endpoint is skipped. Minimum estimated hold is +0.547 ns for each arm; worst setup slack at requested 250 MHz is −2.470 ns control and −1.640 ns adopted. This is the virtual OOC clock model. Physical clock skew, external I/O timing, package/board, power, and multiple speed grades are outside the comparison. No board signoff.
- The two clock counts and data representations are held fixed. No claim of a universal lower bound, FPGA-independent Fmax, or larger/other-target scalability follows from six pairs.

## Reproduce

Provide the pinned OSS CAD Suite (release 2026-12-01, archive SHA256 `0c8a46ef2026f4672916534f2c417c55eb378988ad5961bb01b9c09ff7c1bb93`) and an exact local checkout of 224a6c5. The evaluation does not submit or flash anything:

```sh
./reproduce.sh /path/to/oss-cad-suite/bin /path/to/reference /new/work/path
```

See [per-seed path breakdown and device resources](evidence/holdout.csv), [frozen training and holdout inputs](evidence/FROZEN.json), [timing audit](evidence/timing-audit.log), [routed and oracle verification](evidence/verify-routes.log), and [tool file hashes](TOOL-SHA256SUMS). Raw reports and proof receipts are under `evidence/`. The exact routed netlists are produced by reproduction; their recorded hashes are supplied without copying the 12 giant netlists. Hashes of generated JSON can depend on the installed tool paths captured by synthesis.

The raw per-seed timing reports are stored losslessly as `.json.gz`. Paths in the proof and simulation logs are normalized for publication. No captured timing values were changed.
