# Auxiliary no-forward interlock: admission wait, not an equal-contract A/B

Use the same read register and physical 1R1W x2 NORMAL RAM contract as the two-clock conditional debit experiment. A nonzero request enters SRAM at edge `i`, has its registered result at `i+2`, and a successful positive update writes at `i+3`. A same-key nonzero read cannot use that row until `i+4` on success (which prohibits a same-row physical collision at `i+3`); on rejection, it can start at `i+3` once the decision flop is known. This is a simple in-order interlock with no early speculative reject signal. A known zero is a true no-op and may take an in-order slot without reading or writing RAM; this helps the auxiliary, it never masks a pending prior write when a later nonzero reaches the head. Distinct nonconflicting keys are not stalled unless queued behind a stalled head. There is no extra update port.

For offered edge `a_j`, issue edge `i_j`, and the previous nonzero request `p` for that key, the earliest schedule within this interlock is

```text
i_j=max(a_j, i_(j-1)+1, i_p+d_p)
d_p=4 on success, 3 on rejection
offered-to-result = (i_j-a_j)+2
```

Drop the third term for a zero debit or missing `p`. The term is necessary by the hazard relation above; it is sufficient because old same-key nonzero operations are spaced apart, no younger request can bypass the in-order issue head, and the one write per issue has fixed displacement +3. No read depends on a physical same-row collision. `interlock.py` checks this closed schedule against an independent cycle/event simulator and sequential result/row oracle. Bubbles, zero and deterministic adversarial streams are included. This is not a claim every possible no-forward circuit has the same hazard-detection latency; it is the chosen unchanged-epoch auxiliary.

Illustrative synthetic traces offered one/cycle:

| Trace | Issue rate in sustained phase | First → final offered-to-result |
|---|---:|---:|
| 64 successes, one key | 1/4 | 2 → 191 cycles |
| 64 rejections, one key | 1/3 | 2 → 128 cycles |
| Successes, 2/3/4 keys round robin | 1/2, 3/4, 1 | quantified by trace |
| Either real II=1 benchmark arm | 1 | 2 → 2 cycles |

This is a **finite trace** model with the offered request's wait outside the core, not enough buffering to sustain over-drive indefinitely. A full single key cannot continue successful positive debits indefinitely without replenishment; give it enough initial balance to sustain a long finite request run. See `traces.csv` for synthetic uniform, hot-key, mixed success/reject and zero observations. Real queue/policer distributions require user data and were not measured.

Backpressure intentionally violates the primary benchmark's arbitrary-key, never-stall requirement. The auxiliary is useful to show which collisions produce user-facing waiting; do not use it instead of the contract-matched one-lane forwarding baseline or treat identical clocks here as demonstrated equal physical frequencies. No P&R, resource claim, power result, or deployment.
