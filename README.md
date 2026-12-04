# Fully Pipelined Conditional Atomic Update

## Current implementation

The ECP5 core accepts one request per clock and returns the result two clocks
later. The tested configuration has 8,192 independent 64-bit balances,
one read port and one write port. The adopted floorplan reports
185.24 MHz and a 10.797 ns two-clock response at the median frequency
over 36 matched routes. These are out-of-context post-route estimates,
not board measurements. No sampled route reached 200 MHz.

- [Refinement argument](research/single-slot.md): which state each request sees and why collisions are excluded.
- [FPGA implementation and checks](fpga/README.md): RTL entry point, build commands, and proof scope.
- [Placement measurements](fpga/measurements/README.md): comparison conditions, results, and per-seed data.

## Research question

Can a hardware architecture sustain one conditional atomic update per clock cycle for arbitrary dependencies, while shortening the state-update feedback path relative to a conventional implementation without prohibitive hardware cost?

## Operation

A request carries a valid key and an unsigned amount. It subtracts the amount from the keyed state if sufficient state remains, and returns whether the subtraction took place. Otherwise it leaves the state unchanged.

~~~ocaml
let update key amount =
  let s = memory.(key) in
  if s >= amount then begin
    memory.(key) <- s - amount;
    true
  end else
    false
~~~

Back-to-back requests may target the same key indefinitely. Each must observe the result of every earlier accepted request to that key, even when requests arrive faster than earlier results are returned. An amount of zero succeeds and leaves the state value unchanged.

## Formal specification

Fix a finite key set $K$ and finite widths for the unsigned states and amounts. Compare their numerical values even if the widths differ. Let $M_t$ be the sequential state after processing the first $t$ requests, beginning at an arbitrary initial state $M_0$. For request $(k_t,x_t)$ accepted in cycle $t$:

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

For a fixed integer latency $L$, the output in cycle $t+L$ must be $y_{t+L}=b_t$. Both the result sequence and the logical state must match the sequential reference for every finite prefix of every stream. The physical representation of the state need not be the same as in the reference.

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

## Evaluation

- **Correctness:** establish an invariant or equivalent refinement argument for arbitrary stream length and initial state. Check same-key sequences that mix success and failure, zero amounts, exact depletion, maximum-width values, and interleaved keys.
- **Feedback timing:** identify the state representation, the state-dependent work that must finish in one cycle, and the recurrence that supplies the next same-key request. Compare with a conventional implementation using the same widths, memory assumptions, target, and timing methodology. An optimized conditional subtract with a borrow or compare and same-key forwarding is a useful baseline.
- **Costs and scaling:** report the feedback critical path, achievable clock frequency, initiation interval, end-to-end latency, and hardware resources. Vary state width and key capacity; count any added storage, ports, arithmetic, and selection logic.

Delaying outputs or inserting pipeline registers without reducing the state-update feedback path does not meet the optimization objective. No algorithm, implementation language, verification method, hardware target, or clock frequency is prescribed.
