# Fully Pipelined Conditional Atomic Update

A keyed conditional debit that accepts one request every clock and returns
its result exactly two clocks later. The same guarantee holds when every
request targets the same key. There are no stalls, retries, or reordering.

## ECP5 implementation

| Property | Result |
| --- | --- |
| State | 8,192 balances, 64 bits each |
| Memory | One physical read port and one write port, using 32 embedded RAM blocks |
| Initiation interval / response | 1 clock / 2 clocks |
| Logic | 117 logic LUT4s, 154 carry cells (271 packed COMB total), 449 fabric FFs, no DSPs |
| Median over 36 placement seeds | 185.24 MHz, 185.24 million updates/s, 10.797 ns response |
| Sampled frequency range | 180.96–187.34 MHz |

Timing comes from out-of-context post-route analysis of an ECP5-25,
speed grade −6. It is not a board measurement.

Each request sees the newest successful update to its key, including
updates that have yet to reach RAM. If a physical write to that row would
coincide with the read, the core suppresses the read and uses the forwarded
snapshot. A zero debit succeeds without a physical write.

- [Refinement argument](research/single-slot.md): schedule, forwarding invariant, and proof scope.
- [Implementation and reproduction](fpga/README.md): RTL, simulation, formal checks, and pinned tools.
- [Placement results](fpga/measurements/README.md): paired seeds, critical paths, and raw data.
- [Forwarding-order evaluation](fpga/evaluation/forwarding-order/README.md): matched select-before-update control and reproducible results.
- [Interlock model](fpga/evaluation/interlock-model/README.md): offered-to-result wait without forwarding; not a matched timing competitor.

## Operation

A request names a key and an unsigned amount. It succeeds when the balance
is at least that amount, subtracts it, and returns true. Otherwise it
returns false and leaves the balance unchanged.

~~~ocaml
let update key amount =
  let s = memory.(key) in
  if s >= amount then begin
    memory.(key) <- s - amount;
    true
  end else
    false
~~~

## Formal specification

Let $K$ be a finite key set and let the unsigned balances and amounts have
fixed widths, which need not match. Compare their numerical values.
Starting from an arbitrary initial state $M_0$, let $M_t$ be the state after
the first $t$ sequential updates. For request $(k_t,x_t)$ accepted in cycle $t$:

$$
b_t = \mathbf{1}\{M_t[k_t] \ge x_t\}.
$$

For every $k\in K$:

$$
M_{t+1}[k] =
\begin{cases}
M_t[k] - x_t & \text{if } k=k_t \text{ and } b_t=1,\\
M_t[k] & \text{otherwise}.
\end{cases}
$$

For fixed integer latency $L$, the result in cycle $t+L$ must be
$y_{t+L}=b_t$. The result sequence and logical state must match the
sequential reference for every finite prefix of every stream. The physical
state may use a different representation.

## Hard constraints

| Parameter | Requirement |
| --- | --- |
| Initiation interval | $II=1$: accept a request every cycle |
| Output throughput | One result per cycle under continuous input, after filling |
| Latency | Fixed and deterministic |
| Key distribution | Arbitrary, including an uninterrupted same-key stream of any length |
| Stalls | Not permitted |
| Ordering | Preserve input order and sequential semantics; no request reordering |
| Replay or rollback | Not permitted |
| Resources | Finite for fixed width and key capacity, independent of stream length |
| Clock domain | Single |

All requests are valid and the output consumer is always ready. There is no assumed limit on the number of consecutive successful or failed requests to a key.

## Research objective

The general question is how much of the state-dependent work must remain
on the one-cycle feedback path. A candidate should keep the contract
above and shorten that path relative to a comparable design without
unreasonable hardware cost.

- **Correctness:** prove refinement for arbitrary initial state and stream
  length. Exercise repeated keys, success and failure, zero, exact depletion,
  maximum-width values, and interleaved keys.
- **Feedback:** identify the state that crosses each cycle and the work it
  depends on. Compare against conditional subtraction with same-key
  forwarding at the same widths, capacity, target, and timing conditions.
- **Cost:** report clock frequency, response latency, throughput, and area.
  Count memory ports and any added storage, arithmetic, or selection logic
  when varying width and capacity.

Adding output delay alone does not shorten the feedback path. The
research question is independent of the FPGA, implementation language,
proof method, and target frequency.
