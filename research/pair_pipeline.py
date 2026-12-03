#!/usr/bin/env python3
"""Executable model for pair-pipeline.md (Python 3.10+, standard library only)."""

from collections import deque
from dataclasses import dataclass
from itertools import product
from random import Random
from typing import Iterable


@dataclass(frozen=True, slots=True)
class Request:
    key: int
    amount: int


Slot = Request | None
Result = bool | None
Pair = tuple[Slot, Slot]
Candidate = tuple[bool, int]


def sequential(memory: list[int], slot: Slot) -> Result:
    if slot is None:
        return None
    state = memory[slot.key]
    if state < slot.amount:
        return False
    memory[slot.key] = state - slot.amount
    return True


@dataclass(frozen=True, slots=True)
class Frame:
    slots: Pair
    keys: tuple[int, int]
    amounts: tuple[int, int, int]


def prepare(slots: Pair, limit: int) -> Frame:
    left, right = slots
    # An absent lane is an identity debit; only its response is masked.
    k0, x = (left.key, min(left.amount, limit)) if left else (0, 0)
    k1, y = (right.key, min(right.amount, limit)) if right else (0, 0)
    return Frame(slots, (k0, k1), (x, y, min(x + y, limit)))


def prefix(g: int, p: int, low: int, high: int, mask: int) -> tuple[int, int]:
    # Bits are parallel independent cells, not one wide arithmetic operation.
    for level in range(low, high):
        distance = 1 << level
        g, p = ((g | (p & (g << distance))) & mask,
                (p & ((p << distance) | ((1 << distance) - 1))) & mask)
    return g, p


@dataclass(frozen=True, slots=True)
class Partial:
    q: int
    g: int
    p: int
    impossible: bool


def begin_subtract(s: int, clipped: int, w: int, cut: int) -> Partial:
    limit = 1 << w
    mask = limit - 1
    a = clipped & mask
    q = s ^ a
    g, p = prefix(a & ~s, q ^ mask, 0, cut, mask)
    return Partial(q, g, p, clipped == limit)


def finish_subtract(part: Partial, w: int, cut: int) -> Candidate:
    mask = (1 << w) - 1
    g, _ = prefix(part.g, part.p, cut, (w - 1).bit_length(), mask)
    return (not part.impossible and not (g >> (w - 1)),
            part.q ^ ((g << 1) & mask))


def select(same: bool, left: Candidate, right: Candidate,
           joint: Candidate) -> tuple[bool, bool, int | None, int | None]:
    a, dx = left
    b, dy = right
    c, dxy = joint
    both = same and c
    only_right_same = same and not a and b
    right_different = not same and b
    b1 = both or only_right_same or right_different
    write0 = a or (same and b)
    return (a, b1, (dxy if both else dy if only_right_same else dx) if write0 else None,
            dy if right_different else None)


@dataclass(frozen=True, slots=True)
class Evaluating:
    frame: Frame
    partial: tuple[Partial, Partial, Partial]


class PairPipeline:
    """One tick per rising edge; only finite pipeline registers are retained."""

    def __init__(self, initial: tuple[int, ...], w: int, amount_width: int, *,
                 prep_cycles: int = 1, cut: int | None = None,
                 old_data_forward: bool = False) -> None:
        assert initial and w >= 1 and amount_width >= 1 and prep_cycles >= 1
        assert all(0 <= s < (1 << w) for s in initial)
        self.memory = list(initial)
        self.w = w
        self.limit = 1 << w
        self.amount_limit = 1 << amount_width
        h = (w - 1).bit_length()
        self.cut = min(h, (h + 3) // 2) if cut is None else cut
        assert 0 <= self.cut <= h
        self.latency = prep_cycles + 3
        self.old_data_forward = old_data_forward
        self.odd = False
        self.first: Slot = None
        self.preparing: deque[Frame | None] = deque([None] * prep_cycles)
        self.front: Evaluating | None = None
        self.back: Evaluating | None = None
        self.tail: tuple[Result] | None = None

    def step(self, incoming: Slot) -> Result:
        if incoming is not None:
            assert 0 <= incoming.key < len(self.memory)
            assert 0 <= incoming.amount < self.amount_limit
        entered = self.preparing.popleft()
        if self.odd:
            self.preparing.append(prepare((self.first, incoming), self.limit))
            self.first = None
        else:
            self.preparing.append(None)
            self.first = incoming
        self.odd = not self.odd

        writes: dict[int, int] = {}
        output = None if self.tail is None else self.tail[0]
        if self.back is not None:
            assert self.tail is None
            frame = self.back.frame
            k0, k1 = frame.keys
            left, right, joint = self.back.partial
            b0, b1, w0, w1 = select(k0 == k1, finish_subtract(left, self.w, self.cut),
                                    finish_subtract(right, self.w, self.cut),
                                    finish_subtract(joint, self.w, self.cut))
            if w0 is not None:
                writes[k0] = w0
            if w1 is not None:
                assert k1 not in writes
                writes[k1] = w1
            output = b0 if frame.slots[0] is not None else None
            self.tail = (b1 if frame.slots[1] is not None else None,)
        else:
            self.tail = None

        # Old-data read occurring at the same edge as a preceding pair's write:
        # only the two actual enabled writes can invalidate these two reads.
        if self.old_data_forward and entered is not None:
            k0, k1 = entered.keys
            words = (writes.get(k0, self.memory[k0]), writes.get(k1, self.memory[k1]))
        for key, value in writes.items():
            self.memory[key] = value
        self.back, self.front = self.front, None
        if entered is not None:
            k0, k1 = entered.keys
            s0, s1 = words if self.old_data_forward else (self.memory[k0], self.memory[k1])
            x, y, total = entered.amounts
            self.front = Evaluating(entered, (begin_subtract(s0, x, self.w, self.cut),
                                               begin_subtract(s1, y, self.w, self.cut),
                                               begin_subtract(s0, total, self.w, self.cut)))
        return output

    def logical_state(self) -> tuple[int, ...]:
        memory = self.memory.copy()
        # Pending inputs, oldest first. Tail contains responses only, not work.
        for stage in (self.back, self.front):
            if stage is not None:
                for slot in stage.frame.slots:
                    sequential(memory, slot)
        for frame in self.preparing:
            if frame is not None:
                for slot in frame.slots:
                    sequential(memory, slot)
        sequential(memory, self.first)
        return tuple(memory)


def compare_trace(initial: tuple[int, ...], slots: Iterable[Slot], w: int, a: int,
                  *, prep_cycles: int, forward: bool, cut: int | None = None) -> int:
    machine = PairPipeline(initial, w, a, prep_cycles=prep_cycles, cut=cut,
                           old_data_forward=forward)
    ref = list(initial)
    outputs: deque[Result] = deque([None] * machine.latency)
    accepted = 0

    def edge(incoming: Slot) -> None:
        expected = outputs.popleft()
        outputs.append(sequential(ref, incoming))
        observed = machine.step(incoming)
        assert observed is expected, (incoming, expected, observed)
        assert machine.logical_state() == tuple(ref), (incoming, ref)

    for slot in slots:
        edge(slot)
        accepted += slot is not None
    # Fixed slot phase also guarantees termination of a stream ending mid-pair.
    for _ in range(machine.latency + 1):
        edge(None)
    assert machine.memory == ref
    return accepted


def exhaust_arithmetic() -> tuple[int, int]:
    borrow_cases = pair_cases = 0
    for w in range(1, 7):
        limit = 1 << w
        h = (w - 1).bit_length()
        candidates: dict[tuple[int, int], Candidate] = {}
        for s, x in product(range(limit), range(limit + 1)):
            expected = (s >= x, (s - (x & (limit - 1))) % limit)
            for cut in range(h + 1):
                assert finish_subtract(begin_subtract(s, x, w, cut), w, cut) == expected
                borrow_cases += 1
            candidates[s, x] = expected
        # All ordinary widths 1..6, plus unequal amount widths.
        amount_widths = (w, 1) if w == 4 else (w, w + 2) if w in (1, 2) else (w,)
        for a in amount_widths:
            for s, x, y in product(range(limit), range(1 << a), range(1 << a)):
                cx, cy = min(x, limit), min(y, limit)
                total = min(cx + cy, limit)
                assert total == min(x + y, limit)
                b0, b1, d, unused = select(True, candidates[s, cx], candidates[s, cy],
                                           candidates[s, total])
                ref = [s]
                want0, want1 = sequential(ref, Request(0, x)), sequential(ref, Request(0, y))
                assert (b0, b1, s if d is None else d, unused) == (want0, want1, ref[0], None)
                pair_cases += 1
    return borrow_cases, pair_cases


def exhaust_streams() -> int:
    alphabet = (None,) + tuple(Request(k, x) for k, x in product(range(2), range(2)))
    cases = 0
    for initial in product(range(4), repeat=2):
        for slots in product(alphabet, repeat=4):
            for forward in (False, True):
                compare_trace(initial, slots, 2, 1, prep_cycles=1, forward=forward)
                cases += 1
    return cases


def directed() -> int:
    total = 0
    for forward in (False, True):
        fixtures = (
            ((0,), (Request(0, 1 if i % 2 == 0 else 0) for i in range(20_001)), 1, 1, 2),
            (((1 << 64) - 1,), (Request(0, 1) for _ in range(10_001)), 64, 1, 3),
            ((8, 6), (Request(0, 7), Request(0, 2), Request(1, 7), Request(1, 3),
                     Request(0, 1), None, Request(1, 0), Request(1, 31), Request(1, 3)), 4, 5, 1),
        )
        for initial, slots, w, a, prep in fixtures:
            total += compare_trace(initial, slots, w, a, prep_cycles=prep, forward=forward)
    return total


def randomized() -> int:
    rng = Random(0xCAA2)
    total = 0
    for w, a, keys, prep, cut in ((1, 5, 1, 1, 0), (3, 1, 3, 2, 1),
                                 (33, 65, 5, 4, 5), (137, 17, 8, 3, 8)):
        initial = tuple(rng.randrange(1 << w) for _ in range(keys))

        def stream() -> Iterable[Slot]:
            previous = 0
            for _ in range(6_001):
                case = rng.randrange(8)
                if case == 0:
                    yield None
                    continue
                key = previous if case < 5 else rng.randrange(keys)
                previous = key
                amount = (0 if case == 1 else 1 if case == 2 else
                          (1 << a) - 1 if case == 3 else rng.randrange(1 << min(a, w)) if case < 7
                          else rng.randrange(1 << a))
                yield Request(key, amount)

        slots = tuple(stream())
        for forward in (False, True):
            total += compare_trace(initial, slots, w, a, prep_cycles=prep, forward=forward, cut=cut)
    return total


def main() -> None:
    if not __debug__:
        raise SystemExit("do not disable assertions for the oracle")
    borrow, pair = exhaust_arithmetic()
    print(f"PASS: {borrow:,} subtract/prefix-cut checks; {pair:,} same-key pairs")
    print(f"PASS: {exhaust_streams():,} exhaustive stream/policy cases (K=2, W=2, A=1, four slots)")
    print(f"PASS: {directed():,} directed requests; {randomized():,} seeded randomized requests")
    print("These are finite checks; the unbounded refinement proof is in pair-pipeline.md.")


if __name__ == "__main__":
    main()
