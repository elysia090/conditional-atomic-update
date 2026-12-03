#!/usr/bin/env python3
"""Single-bank cycle model and oracle (Python 3.10+, standard library only)."""

from collections import deque
from dataclasses import dataclass
from itertools import product
from random import Random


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
    # Compute data independently of the write enable; a disabled word is unused.
    # Factoring on a makes the first data word two muxes after the lane outputs.
    data0 = (dxy if both else dx) if a else dy
    return (a, b1, data0 if write0 else None, dy if right_different else None)


@dataclass(frozen=True, slots=True)
class Evaluating:
    frame: Frame
    partial: tuple[Partial, Partial, Partial]

# One actual SRAM write is absent or (row, data).
Write = tuple[int, int] | None
Match = tuple[bool, bool]
POLICIES = ("old", "new", "arbitrary")


def overlay(words, write: Write):
    if write is not None:
        words[write[0]] = write[1]


def read_word(words, key, write: Write, policy, mask):
    old = words[key]
    if write is None or write[0] != key or policy == "old":
        return old
    if policy == "new":
        return write[1]
    assert policy == "arbitrary"
    return (old ^ write[1] ^ mask) & mask


@dataclass(frozen=True, slots=True)
class Complete:
    guard: bool
    word: int
    q: int
    borrow_in: int


def finish_cut(part, w, cut):
    mask = (1 << w) - 1
    g, _ = prefix(part.g, part.p, cut, (w - 1).bit_length(), mask)
    borrow_in = (g << 1) & mask
    guard = not part.impossible and not (g >> (w - 1))
    return Complete(guard, part.q ^ borrow_in, part.q, borrow_in)


def transfer_leaf(candidate, amount, mask):
    """Pretransform q in parallel with prefix, then use one gate from borrow."""
    t = amount & mask
    q, b = candidate.q, candidate.borrow_in
    next_q = (q ^ t) ^ b
    next_g = ((t & q & b) | (t & ~q & ~b)) & mask
    return Partial(next_q, next_g, next_q ^ mask, amount == mask + 1)


def next_cut(leaf, cut, mask):
    g, p = prefix(leaf.g, leaf.p, 0, cut, mask)
    return Partial(leaf.q, g, p, leaf.impossible)


@dataclass(frozen=True, slots=True)
class Wires:
    frame: Frame
    signals: tuple[Complete, Complete, Complete]

    def enable(self, f0: bool, f1: bool) -> bool:
        x, y, _ = self.frame.amounts
        k0, k1 = self.frame.keys
        e = k0 == k1
        a, b, c = (lane.guard for lane in self.signals)
        # The four OR terms are qualified in parallel. Static key/phase,
        # positivity and feasibility belong to each first-level gate.
        return ((f0 and x > 0 and a) or (f0 and e and y > 0 and c)
                or (f0 and e and y > 0 and b and not a)
                or (f1 and not e and y > 0 and b))

    def steer(self, f0: bool, x, y, z):
        left, _, joint = self.signals
        both = self.frame.keys[0] == self.frame.keys[1] and joint.guard
        return (z if both else x) if f0 and left.guard else y

    def physical(self, first_phase: bool) -> Write:
        if not self.enable(first_phase, not first_phase):
            return None
        key = self.frame.keys[0 if first_phase else 1]
        return key, self.steer(first_phase, *(lane.word for lane in self.signals))

    def correct_word(self, raw, matches: Match):
        f0, f1 = matches
        if not self.enable(f0, f1):
            return raw
        return self.steer(f0, *(lane.word for lane in self.signals))

    def correct_leaf(self, raw, matches: Match, amount, mask):
        f0, f1 = matches
        if not self.enable(f0, f1):
            return raw
        # The three transfers occur in parallel before steering fields.
        return self.steer(f0, *(transfer_leaf(lane, amount, mask) for lane in self.signals))

    def bits(self):
        a, b, c = (lane.guard for lane in self.signals)
        e = self.frame.keys[0] == self.frame.keys[1]
        return (a if self.frame.slots[0] is not None else None,
                ((e and c) or (b and not (e and a))) if self.frame.slots[1] is not None else None)


@dataclass(frozen=True, slots=True)
class Plan:
    frame: Frame
    older_first: Match                # lane 0 vs. pair i-2 W0/W1
    older_second: bool                # lane 1 vs. pair i-2 W1 at drain
    latest: tuple[Match, Match]       # each lane vs. pair i-1 W0/W1


@dataclass(frozen=True, slots=True)
class Tap:
    out: bool | None
    read: int | None
    raw: int | None
    physical: Write
    committed: Pair | None
    early: int | None
    late: int | None
    leaves: tuple[Partial, Partial, Partial] | None


class OneBank:
    """One synchronous read/write bank. A held cut drives both write phases."""

    def __init__(self, initial, w, amount_width, prep, policy, cut=None):
        assert initial and w >= 1 and amount_width >= 1 and prep >= 3
        assert all(0 <= v < (1 << w) for v in initial)
        assert policy in POLICIES
        self.bank = list(initial)
        self.w, self.mask, self.amount_limit = w, (1 << w) - 1, 1 << amount_width
        self.policy, self.latency = policy, prep + 3
        h = (w - 1).bit_length()
        self.cut = min(h, (h + 2) // 2) if cut is None else cut
        assert 0 <= self.cut <= h
        self.odd, self.first = False, None
        self.last_keys = self.penult_keys = None
        self.preparing = deque([None] * (prep - 2))
        self.early = self.base = self.front = self.held_cut = self.delay = self.tail = None
        self.phase = 0  # 0 no write slot, 1 commit/first, 2 drain/second

    def next_plan(self, frame):
        old, prev = self.penult_keys, self.last_keys
        a, b = frame.keys

        def match(key, pair):
            return (False, False) if pair is None else (key == pair[0], key == pair[1])

        self.penult_keys, self.last_keys = prev, frame.keys
        return Plan(frame, match(a, old), match(b, old)[1], (match(a, prev), match(b, prev)))

    def step(self, incoming):
        if incoming is not None:
            assert 0 <= incoming.key < len(self.bank)
            assert 0 <= incoming.amount < self.amount_limit
        launch = self.preparing.popleft()
        if self.odd:
            self.preparing.append(self.next_plan(prepare((self.first, incoming), self.mask + 1)))
            self.first = None
        else:
            self.preparing.append(None)
            self.first = incoming
        self.odd = not self.odd

        first_phase, second_phase = self.phase == 1, self.phase == 2
        late_lane, ready = self.early, self.base
        assert not (launch is not None and late_lane is not None)
        if first_phase:
            assert late_lane is None and self.delay is None and self.tail is None
        if second_phase:
            assert launch is None and ready is None
        wires = None
        previous_second = self.delay
        write = delay = committed = None
        out, new_tail = self.tail, None
        if self.phase:
            f, partials = self.held_cut.frame, self.held_cut.partial
            wires = Wires(f, tuple(finish_cut(part, self.w, self.cut) for part in partials))
            # The old cut, not the delay record, supplies data on both edges.
            write = wires.physical(first_phase)
            if first_phase:
                committed, (out, new_tail) = f.slots, wires.bits()
                delay = wires.physical(False)  # logical overlay and early-read correction identity
            else:
                assert write == previous_second
        self.tail, self.delay = new_tail, delay

        read = raw = early_word = late_word = None
        next_early = next_base = None
        if launch is not None:
            read = launch.frame.keys[0]
            raw = read_word(self.bank, read, write, self.policy, self.mask)
            early_word = raw
            if first_phase:
                assert launch.older_first == tuple(read == k for k in wires.frame.keys)
                early_word = wires.correct_word(raw, launch.older_first)
            x, _, z = launch.frame.amounts
            next_early = (launch, begin_subtract(early_word, x, self.w, 0),
                          begin_subtract(early_word, z, self.w, 0))
        elif late_lane is not None:
            plan, base_x, base_z = late_lane
            read = plan.frame.keys[1]
            raw = read_word(self.bank, read, write, self.policy, self.mask)
            late_word = raw
            if second_phase:
                assert plan.older_second == (read == wires.frame.keys[1])
                if previous_second is not None and plan.older_second:
                    late_word = previous_second[1]
            y = plan.frame.amounts[1]
            next_base = plan, (base_x, begin_subtract(late_word, y, self.w, 0), base_z)
        overlay(self.bank, write)
        self.early, self.base = next_early, next_base

        leaves = next_front = None
        if ready is not None:
            plan, old = ready
            if first_phase:
                leaf_sources = []
                for pos, original, amount in zip((0, 1, 0), old, plan.frame.amounts):
                    matches = plan.latest[pos]
                    assert matches == tuple(plan.frame.keys[pos] == k for k in wires.frame.keys)
                    leaf_sources.append(wires.correct_leaf(original, matches, amount, self.mask))
                leaves = tuple(leaf_sources)
            else:
                leaves = old
            next_front = Evaluating(plan.frame, tuple(next_cut(leaf, self.cut, self.mask) for leaf in leaves))

        # Use held_cut before capture, including the delayed physical write.
        if self.front is not None:
            assert not first_phase and next_front is None
            self.held_cut, self.phase = self.front, 1
        else:
            self.phase = 2 if first_phase else 0
        self.front = next_front
        return Tap(out, read, raw, write, committed, early_word, late_word, leaves)

    def committed_words(self):
        words = self.bank.copy()
        overlay(words, self.delay)
        return tuple(words)

    def pending_slots(self):
        frames = []
        if self.phase == 1:
            frames.append(self.held_cut.frame)
        if self.front is not None:
            frames.append(self.front.frame)
        for item in (self.base, self.early):
            if item is not None:
                frames.append(item[0].frame)
        frames.extend(plan.frame for plan in self.preparing if plan is not None)
        return [slot for frame in frames for slot in frame.slots if slot is not None] + (
            [self.first] if self.first is not None else []
        )


def verify(initial, slots, w, a, prep, policy, cut=None, *, keep=False):
    machine = OneBank(initial, w, a, prep, policy, cut)
    seq = tuple(slots) + (None,) * (machine.latency + 2)
    data, oracle, bits = list(initial), [tuple(initial)], []
    for slot in seq:
        bits.append(sequential(data, slot))
        oracle.append(tuple(data))
    flushed, trace, old_physical = 0, [], initial
    for cycle, slot in enumerate(seq):
        event = machine.step(slot)
        i = cycle - machine.latency
        assert event.out == (bits[i] if i >= 0 else None)
        if i >= 0 and i % 2 == 0:
            assert event.committed == seq[i:i + 2]
            flushed = i + 2
        else:
            assert event.committed is None
        assert machine.committed_words() == oracle[flushed]
        if event.physical is not None:
            key, val = event.physical
            assert old_physical[key] != val
        old_physical = tuple(machine.bank)
        early = cycle - (prep - 1)
        late = cycle - prep
        ready = cycle - (prep + 1)
        if early >= 0 and early % 2 == 0:
            frame = prepare(seq[early:early + 2], 1 << w)
            key = frame.keys[0]
            assert event.read == key and event.early == oracle[max(0, early - 2)][key]
            assert event.late is None
        elif late >= 0 and late % 2 == 0:
            frame = prepare(seq[late:late + 2], 1 << w)
            key = frame.keys[1]
            assert event.read == key and event.late == oracle[max(0, late - 2)][key]
            assert event.early is None
        else:
            assert event.read is None and event.early is None and event.late is None
        if ready >= 0 and ready % 2 == 0:
            frame = prepare(seq[ready:ready + 2], 1 << w)
            expected = tuple(begin_subtract(oracle[ready][frame.keys[pos]], amt, w, 0)
                             for pos, amt in zip((0, 1, 0), frame.amounts))
            assert event.leaves == expected
        else:
            assert event.leaves is None
        pending = machine.pending_slots()
        assert pending == [x for x in seq[flushed:cycle + 1] if x is not None]
        decoded = list(machine.committed_words())
        for request in pending:
            sequential(decoded, request)
        assert tuple(decoded) == oracle[cycle + 1]
        if keep:
            trace.append((event, tuple(machine.bank), machine.committed_words()))
    assert machine.delay is None and tuple(machine.bank) == oracle[-1]
    return trace


def exhaustive_collisions():
    """Every collided word choice, not only the three cycle-model policies."""
    n = 0
    rows, words = range(3), range(2)
    for bank, owner, reads in product(product(words, repeat=3), product(rows, repeat=2),
                                     product(rows, repeat=2)):
        k0, k1 = owner
        r0, r1 = reads
        for d0, d1 in product((None, *words), repeat=2):
            if k0 == k1 and d1 is not None:
                continue
            w0 = None if d0 is None else (k0, d0)
            w1 = None if d1 is None else (k1, d1)
            mid = list(bank)
            overlay(mid, w0)
            expected = mid.copy()
            overlay(expected, w1)
            raw0s = words if w0 is not None and r0 == k0 else (bank[r0],)
            raw1s = words if w1 is not None and r1 == k1 else (mid[r1],)
            matching0 = (w0 if r0 == k0 else w1 if r0 == k1 else None)
            matching1 = w1 if r1 == k1 else None
            for old0, old1 in product(raw0s, raw1s):
                a = matching0[1] if matching0 is not None else old0
                b = matching1[1] if matching1 is not None else old1
                assert (a, b) == (expected[r0], expected[r1])
                n += 1
    return n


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


def main():
    borrow_checks, pair_checks = exhaust_arithmetic()
    direct = exhaustive_collisions()
    choices = (None, *(Request(k, m) for k, m in product(range(2), range(2))))
    scripts = 0
    for initial, slots in product(product(range(2), repeat=2), product(choices, repeat=6)):
        verify(initial, slots, 1, 1, 3, "old")
        verify(initial, slots, 1, 1, 3, "arbitrary")
        scripts += 2
    choices = (None, *(Request(k, m) for k, m in product(range(2), range(4))))
    for slots, policy in product(product(choices, repeat=4), POLICIES):
        verify((1, 3), slots, 2, 2, 4, policy)
        scripts += 1

    # C0=6 for P=3. Pair 2's two samples are at C0 and C0+1.
    older = verify((3, 3, 3), (Request(0, 2), Request(1, 2), Request(2, 1),
                               Request(0, 0), Request(0, 2), Request(1, 2)),
                   2, 2, 3, "old", keep=True)
    assert older[6][0].raw == 3 and older[6][0].early == 1
    assert older[7][0].raw == 3 and older[7][0].late == 1
    assert older[6][1][1] == 3 and older[6][2][1] == 1
    assert older[10][0].out is False and older[11][0].out is False
    # An early sample has to see the older not-yet-written second row too.
    pending = verify((3, 3, 3), (Request(0, 2), Request(1, 2), Request(2, 1),
                                 Request(0, 0), Request(1, 2), None),
                     2, 2, 3, "old", keep=True)
    assert pending[6][0].raw == 3 and pending[6][0].early == 1
    # Pair 1's raw samples predate pair 0, but both new leaf routes see it.
    now0 = verify((1, 2), (Request(0, 1), None, Request(1, 0), Request(0, 1)),
                  2, 2, 3, "old", keep=True)
    assert now0[5][0].late == 1 and now0[6][0].leaves[1] == begin_subtract(0, 1, 2, 0)
    assert now0[9][0].out is False
    now1 = verify((2, 1), (Request(0, 0), Request(1, 1), Request(1, 1), Request(1, 0)),
                  2, 2, 3, "old", keep=True)
    assert now1[5][0].late == 1 and now1[6][0].leaves[0] == begin_subtract(0, 1, 2, 0)
    assert now1[6][1][1] == 1 and now1[6][2][1] == 0 and now1[8][0].out is False

    reqs = 30_001
    verify((0,), (Request(0, i & 1) for i in range(reqs)), 1, 1, 3, "arbitrary")
    verify((1 << 63,), (Request(0, 1) for _ in range(reqs)), 64, 4, 3, "arbitrary", 4)
    rng = Random(0x10102)
    random_requests = 0
    for w, a, k, p, policy in product((3, 8, 64), (2, 65), (1, 3, 9), (3, 6), POLICIES):
        nslots = 257
        initial = tuple(rng.randrange(1 << w) for _ in range(k))
        slots = tuple(None if rng.randrange(8) == 0 else
                      Request(rng.randrange(k),
                              rng.randrange(min(1 << a, 4)) if i % 2 == 0 else rng.randrange(1 << a))
                      for i in range(nslots))
        verify(initial, slots, w, a, p, policy, rng.randrange((w - 1).bit_length() + 1))
        random_requests += sum(slot is not None for slot in slots)
    print(f"PASS: {borrow_checks:,} subtract/prefix-cut checks; {pair_checks:,} same-key arithmetic pairs")
    print(f"PASS: {direct:,} direct snapshots with every small collision word")
    print(f"PASS: {scripts:,} exhaustive small stream/policy cases and 4 directed stale-value witnesses")
    print(f"PASS: {2 * reqs:,} long same-key requests; {random_requests:,} seeded randomized requests")
    print("These are cycle-model checks, not an RTL proof or a hardware timing result.")


if __name__ == "__main__":
    main()
