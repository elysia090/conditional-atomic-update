# Forwarding-order evaluation

Each arm accepts one request per core clock, returns its outcome after
two, and has identical key width, balance width, read/write ports,
initializer, reset behavior and forwarding ages. Compare global OOC
setup timing on ECP5-25/CABGA381 −6, not board clocks or peak update rates.

| Method | Where selection happens |
| --- | --- |
| Ordinary forwarding | Standard Hardcaml muxes choose the latest full state; one widened unsigned subtraction gives the borrow and low word. |
| Strong select-first | Fuse the final newest-state choice into the same native carry half used by the proposal. One carry chain and direct capture, no gratuitous mux stage. |
| Proposed | Evaluate the cold and immediately preceding alternatives independently, then select their matched outputs in native preload registers. |

The [controlled experiment](compare.sh) emits all three from the same
stage builder. They share EBR and read-control placement. Strong
select-first and proposed additionally share all common carry and
local-DI capture sites. The ordinary automatically mapped datapath is
not assigned hand-selected carry sites. The comparison controls this
geometry where supported; it does not claim all layouts were optimized.
The six fixed paired seeds are 463, 467, 479, 487, 491 and 499.

~~~sh
opam exec --switch ca-review -- fpga/evaluation/forwarding-order/compare.sh \
    /path/to/oss-cad-suite/bin ./forwarding-study
~~~

All mapped and routed arms are checked against the same independent
449-bit next-state, 960-pin RAM and response relation. Exact image
bits agree. Timing audits cover every synchronous endpoint for each
arm; direct OOC cuts and modeled hold are reported separately.

## Controlled results

| Method | Median clock (ns) | Median response (ns) | Median Fmax (MHz) | Packed COMB |
| --- | ---: | ---: | ---: | ---: |
| Ordinary forwarding | 8.1940 | 16.388 | 122.04 | 398 |
| Strong select-first | 6.3445 | 12.689 | 157.62 | 257 |
| Proposed | 5.3810 | 10.762 | 185.84 | 263 |

All three use 449 FF, 32 EBR and zero DSPs. The proposed order is
faster than the strong select-first arm in all six pairs. See
[all measured pairs and endpoints](evidence/controlled.csv). These
medians summarize six routed placements under the declared constraints;
they are not a best-possible clock for any method.

## Independently developed strong control

A separately frozen placement comparison uses the same select-first
method with its own layout development. Candidate selection used
three separate seeds (401, 409, 419) and independent held-out pairs
(281, 293, 307, 311, 331, 337). Median estimated Fmax was
158.607 MHz for the strong control and 183.443 MHz for the proposed
order (**+15.66%, 6/6**). Two-clock median response was 12.610 vs
10.903 ns. Both used 449 FF, 32 EBR and no DSPs; packed COMB was 274
vs 271. This whole-design comparison is not an isolated recurrence
delay measurement or proof of global placement optimality.

See [all paired timing rows](evidence/holdout.csv) and
[the frozen inputs](evidence/FROZEN.json). The
[exact reproduction kit and raw reports](https://github.com/elysia090/conditional-atomic-update/tree/52d93b5ceb2c0fa7b1d9066c8fe7ba0ac0b10b85/fpga/evaluation/forwarding-order)
remain available by immutable revision, not as a second production path.
