# Predeclared paired OOC comparison

Reference: elysia090/conditional-atomic-update 224a6c5d78de78536261e8ab7db2bcdfbf3e9686, exact blob hashes in ADOPTED-GIT-BLOBS. Debit-only; no interpreted acquire/release extension.

Both arms: ECP5-25 CABGA381 -6, OOC registered ingress, W64/K8192, production reference initialization, same x2 registered-output NORMAL 1R1W, same admission guard and writes, II=1 L=2. Pin nextpnr command to --freq 250 --timing-allow-fail as the adopted methodology. No board timing or absolute convergence claim.

Candidate placement development: only seeds 401 409 419, at most three layouts, selection by median Fmax, then minimum, then fewer manually constrained cells. Test one frozen configuration on all six paired held-out seeds 281 293 307 311 331 337; no changes after these results. Report all pairs, all resources, exact verification, minima and path types.

Three comparator placements: free architecture placement/routing, exact adopted RAM+matching CE chain/single cold carry row (Y26), and same two RAM bands with deterministic minimax approximate assignment and one carry/mux shoulder row (Y27). Other logic including state FFs remains placed by the same tool, no timing exception is added. Only training seeds are read until selection; published arm uses its exact adopted layout.
The 65 direct-DI capture FFs and LUTs are one nextpnr packing cluster. In both anchored layouts the FF gets its matching local bel, not a separately selected clock stage. The initial placer found the dependent FFs unbound before any timing; remedy adds only the mandatory same-LUT capture placements. No tuning result was discarded.
