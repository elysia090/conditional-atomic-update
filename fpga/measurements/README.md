# ECP5 placement comparison

These results are **out-of-context (OOC) post-route static timing
estimates**, not board measurements. The target is ECP5-25/CABGA381,
speed grade −6, with a 250 MHz timing constraint, a registered producer
and no timing exceptions. The two immutable revisions below contain the exact build and tool pins for this study.

## Repeat the comparison

Use the run and verification commands from each fixed checkout on
the [control (`2ef191a`)](https://github.com/elysia090/conditional-atomic-update/commit/2ef191a5fdb6835cdff8aeaddfad86034744727c)
and [revised layout (`40c4ff1`)](https://github.com/elysia090/conditional-atomic-update/commit/40c4ff163c7c5c20f57251d5f9853740f8c7186b),
with each revision's own floorplan and a separate run directory. Set
the following before both scripts:

```sh
export SEEDS="$(seq 1 36 | xargs)"
```

Seeds 25–36 are the fresh confirmation after the combined layout was
frozen. [`placement-pairs.csv`](placement-pairs.csv) records each pair's
frequency and worst path. The two-clock RTL, RAM image, ports and
transaction schedule are identical in the two designs. The synthesized,
packed input to nextpnr is byte-identical.

## Layout change

The preceding-state (hot) carry chain moved from Y27 to Y24, across
the Y25 EBR row from the cold chain at Y26. The assignment also
exchanges 28 of the 32 two-bit EBR sites to shorten routes into the
cold chain. A shortest-route model without congestion guided the
assignment. It is not a timing bound. Moving only the hot row did not
improve all confirmation groups.

## Results

Both layouts occupy 271 TRELLIS_COMB cells (117 logic LUT4s and
154 carry halves), 449 fabric FFs, 32 EBRs and no DSPs. With II=1, the
frequency in MHz is also the modeled throughput in millions of
updates per second. The response column gives two core clock periods
at the listed median frequency: `2000 / Fmax` ns with Fmax in MHz.

| Matched seeds | Control median MHz | Revised median MHz | Revised response ns at median | Faster seeds |
| --- | ---: | ---: | ---: | ---: |
| 1–6 | 180.41 | 184.60 | 10.834 | 6/6 |
| 7–12 | 181.94 | 185.58 | 10.777 | 6/6 |
| 13–18 | 182.47 | 184.91 | 10.816 | 4/6 |
| 19–24 | 183.26 | 185.56 | 10.778 | 5/6 |
| 25–36 (fresh) | 181.13 | 184.33 | 10.850 | 10/12 |
| **All 36** | **181.89** | **185.24** | **10.797** | **31/36** |

The slowest sampled route rose from 169.09 to 180.96 MHz, and 32/36
routes meet 11 ns rather than 18/36. Seeds 13, 17, 20, 30 and 34
regressed. The fastest revised route reached 187.34 MHz. Neither
200 nor 250 MHz was reached.

On the revised layout, 21/36 worst paths start at an EBR output and
end at the answer FF's cold DI. Their median route/logic contributions
are 1.402 / 2.980 ns. The other 15 end at a hot M input (14 state,
one answer), with medians of 1.941 / 2.980 ns. These components
exclude clock-to-Q and setup; Fmax uses the full path.

The earlier [three-clock design (`0c61d7e`)](https://github.com/elysia090/conditional-atomic-update/commit/0c61d7e9c38d34971dcd296263cb37be6abfa790)
reported 168.28 MHz / 17.83 ns on seeds 1–6, with 335 packed COMB
cells and 592 FFs. It is historical context, not the paired control.

All 36 revised routes passed the placed-cone checks in the fixed revised checkout.
No result here is a board frequency guarantee or a general lower bound.
