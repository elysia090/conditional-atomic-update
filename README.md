# Fully pipelined conditional atomic update

For each request (key, amount), subtract from the newest balance if it
covers the amount; otherwise leave it unchanged. The core accepts one
request every clock and returns the result two clocks later, even when
every request targets the same key. No stalls, reordering or replay.

The reference is sequential execution over arbitrary initial balances.
An accepted zero succeeds without a write. Reset discards uncommitted
requests, keeps RAM, and suppresses traffic while asserted.

## Method

A standard read–modify–write pipeline selects the newest forwarded state
and then evaluates the update. Here the cold and immediate-predecessor
alternatives are evaluated independently; one late select captures the
corresponding flag and next state. Both constructions use the same
forwarding invariant and the same number of response clocks.

[The two-clock argument](research/single-slot.md) derives the schedule
and states which circuit choices the proof forces. The
[FPGA comparison](fpga/evaluation/forwarding-order/README.md) distinguishes
the ordinary implementation, a strong native select-first control and
the proposed method. A separately optimized six-pair control shows
**+15.66% median estimated Fmax** for the proposed order. This is a
whole-design ECP5 comparison, not a silicon measurement or an isolated
feedback-delay bound.

## Reproduce

Use [Lean 4.27.0](lean-toolchain), OCaml 5.3.0, Dune 3.20.2,
Hardcaml v0.17.1 and [OSS CAD Suite 2026-12-01](https://github.com/YosysHQ/oss-cad-suite-build/releases/expanded_assets/2026-12-01).
The complete run needs Linux x86-64, Python 3, a C++ compiler and make.
It requires no board or privileged installation.

~~~sh
opam switch create ca-review ocaml-base-compiler.5.3.0
opam install --switch ca-review dune.3.20.2 hardcaml.v0.17.1
opam exec --switch ca-review -- ./reproduce.sh /path/to/oss-cad-suite/bin ./review-run
~~~

The run directory must not exist. The entry checks Lean, runs the exact
generated design in simulation, proves the mapped and placed transitions,
checks the temporal proof, audits timing and verifies serialized memory
and register modes. Everything generated stays in the run directory.

[FPGA implementation and run outputs](fpga/README.md) explain the
default route, the two-clock core boundary and the distinction between
an OOC timing report and the offline bitstream check.
