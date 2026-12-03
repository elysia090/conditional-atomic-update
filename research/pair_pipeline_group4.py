#!/usr/bin/env python3
"""Cycle witness for the P/G/D0 LUT4-local B2 single-bank design."""

from collections import deque
from dataclasses import dataclass
from itertools import product
from random import Random

from pair_pipeline import Request, overlay, prefix, prepare, read_word, sequential

POLICIES = ("old", "new", "arbitrary")


@dataclass(frozen=True, slots=True)
class Table:
    P: int
    G: int
    D0: int

    def word(self, incoming):
        return (self.D0 - incoming) & 3


def table(s, d):
    s0, s1, d0, d1 = s & 1, (s >> 1) & 1, d & 1, (d >> 1) & 1
    q0, q1 = s0 ^ d0, s1 ^ d1
    p0, p1 = q0 ^ 1, q1 ^ 1
    g0, g1 = d0 & (s0 ^ 1), d1 & (s1 ^ 1)
    return Table(p1 & p0, g1 | (p1 & g0), q0 | ((q1 ^ g0) << 1))


# LUT argument order: D0 low, D0 high, next amount low, next amount high.
# Each row is (P, G, D0 low, D0 high) for the specified preceding borrow.
TRANSFER_INIT = ((0x8421, 0x7310, 0x5a5a, 0x639c), (0x1842, 0xe620, 0xa5a5, 0xc639))


def lut4_transfer(d0, dest, borrow):
    idx=(d0 & 3) | ((dest & 3) << 2)
    P,G,lo,hi=tuple((init >> idx) & 1 for init in TRANSFER_INIT[borrow])
    return Table(P,G,lo | (hi << 1))


def tables(word, d, groups):
    return tuple(table(word >> (2*i), d >> (2*i)) for i in range(groups))


@dataclass(frozen=True, slots=True)
class Plan:
    frame: object
    oldest0: bool
    older: tuple
    prior: tuple


def matches(keys, probes):
    if keys is None:
        return ((False,False),(False,False))
    return tuple(tuple(a == b for b in keys) for a in probes)


def plan(frame, preceding):
    latest, older, oldest = reversed(preceding)
    return Plan(frame, matches(oldest,frame.keys)[0][1],
                matches(older,frame.keys), matches(latest,frame.keys))


@dataclass(frozen=True, slots=True)
class Cut:
    frame: object
    future: object
    lanes: tuple


def stage_a(frame, current_tables, future, cut, mgroup):
    lanes = []
    for ts in current_tables:
        g = sum(t.G << i for i,t in enumerate(ts))
        p = sum(t.P << i for i,t in enumerate(ts))
        G,P = prefix(g,p,0,cut,mgroup)
        # Latch only the partial prefix and two low difference bits/group.
        lanes.append((tuple(t.D0 for t in ts),G,P))
    return Cut(frame,future,tuple(lanes))


@dataclass(frozen=True, slots=True)
class Complete:
    success: bool
    word: int
    future: tuple


def complete(c, cut, h, wordmask, groupmask):
    out = []
    for (d0s,G,P), clipped in zip(c.lanes,c.frame.amounts):
        # These two-borrow local tables lie in parallel with the last prefix.
        # In a LUT4 implementation each field is a single four-input LUT.
        pre = tuple(tuple((lut4_transfer(d0,t >> (2*i),0),lut4_transfer(d0,t >> (2*i),1))
                          for i,d0 in enumerate(d0s)) for t in c.future.amounts)
        g,_ = prefix(G,P,cut,h,groupmask)
        inbound = g << 1
        word = sum(((d0-((inbound >> i)&1))&3)<<(2*i) for i,d0 in enumerate(d0s)) & wordmask
        carry = bool(g & (1 << (len(d0s)-1)))
        fut = tuple(tuple(block[(inbound >> i)&1] for i,block in enumerate(lane))
                    for lane in pre)
        out.append(Complete(clipped <= wordmask and not carry,word,fut))
    return Wires(c.frame,c.future,tuple(out))


@dataclass(frozen=True, slots=True)
class Wires:
    frame: object
    future: object
    lanes: tuple

    def enable(self, f0, f1):
        x,y,_ = self.frame.amounts
        a,b,c = (v.success for v in self.lanes)
        e = self.frame.keys[0] == self.frame.keys[1]
        return ((f0 and x>0 and a) or (f0 and e and y>0 and c)
                or (f0 and e and y>0 and b and not a) or (f1 and not e and y>0 and b))

    def phase_write(self, p0):
        a,_,c = (v.success for v in self.lanes)
        C = self.frame.keys[0] == self.frame.keys[1] and c
        x,y,z = (v.word for v in self.lanes)
        return (self.frame.keys[0 if p0 else 1], (z if C else x) if p0 and a else y) \
            if self.enable(p0, not p0) else None

    def select(self, matches, raw, x, y, z):
        q0,q1 = matches
        e = self.frame.keys[0] == self.frame.keys[1]
        a,b,c = (v.success for v in self.lanes)
        A, B, C = q0 and a, ((q0 and e) or (not q0 and q1)) and b, e and c
        return (z if C else x) if A else (y if B else raw)

    def word(self, matches, raw):
        q0,q1=matches
        a,_,c=(v.success for v in self.lanes)
        C=c and self.frame.keys[0] == self.frame.keys[1]
        x,y,z=(v.word for v in self.lanes)
        newest=(z if C else x) if q0 and a else y
        return newest if self.enable(q0,q1) else raw

    def new_tables(self, matches, base):
        return tuple(self.select(matches[pos], base[i], *(v.future[i] for v in self.lanes))
                     for i,pos in enumerate((0,1,0)))

    def bits(self):
        a,b,c = (v.success for v in self.lanes)
        e = self.frame.keys[0] == self.frame.keys[1]
        return (a if self.frame.slots[0] is not None else None,
                ((e and c) or (b and not (e and a))) if self.frame.slots[1] is not None else None)


@dataclass(frozen=True, slots=True)
class Tap:
    out: object
    commit: object
    read: object
    start: object
    write: object


class OneGroupBank:
    def __init__(self, initial, w, P, policy, cut=None):
        assert w>=1 and P>=4 and initial and policy in POLICIES
        self.bank = list(initial)
        self.mask = (1<<w)-1
        assert all(0<=s<=self.mask for s in initial)
        self.n = (w+1)//2
        self.h = (self.n-1).bit_length()
        self.cut = min(self.h,4) if cut is None else cut
        assert 0<=self.cut<=self.h
        self.mg = (1<<self.n)-1
        self.latency, self.policy = P+3, policy
        self.queue=deque([None]*(P-3))
        self.history=deque([None]*3,maxlen=3)
        self.first_slot, self.odd=None,False
        self.first=None
        self.wait=self.ready=self.front=self.held=self.delayed=self.tail=None
        self.phase=0

    def tick(self, request):
        launch = self.queue.popleft()
        if self.odd:
            frame = prepare((self.first,request),self.mask+1)
            self.queue.append(plan(frame,self.history))
            self.history.append(frame.keys)
            self.first=None
        else:
            self.queue.append(None)
            self.first=request
        self.odd = not self.odd

        old_first, waiting, ready = self.first_slot,self.wait,self.ready
        assert not (launch is not None and old_first)
        held_second=self.delayed
        first_phase,second_phase=self.phase==1,self.phase==2
        if first_phase:
            assert launch is None and held_second is None and self.tail is None
        if second_phase:
            assert not old_first and ready is None

        wires=commit=write=delay=tail=None
        out=self.tail
        if self.phase:
            wires=complete(self.held,self.cut,self.h,self.mask,self.mg)
            write=wires.phase_write(first_phase)
            if first_phase:
                commit=self.held.frame.slots
                out,tail=wires.bits()
                delay=wires.phase_write(False)
            else:
                assert write==held_second

        sample=new_first=new_wait=None
        if launch is not None:
            k0=launch.frame.keys[0]
            raw=read_word(self.bank,k0,write,self.policy,self.mask)
            fixed=raw
            if second_phase:
                assert launch.oldest0 == (k0 == wires.frame.keys[1])
                if launch.oldest0 and held_second is not None:
                    fixed=held_second[1]
            new_first=launch,fixed
            sample=0,k0,(fixed,),raw
        elif old_first:
            future,older_raw0=old_first
            k0,k1=future.frame.keys
            raw=read_word(self.bank,k1,write,self.policy,self.mask)
            words=(older_raw0, raw)
            if first_phase:
                assert future.older==matches(wires.frame.keys,future.frame.keys)
                words=tuple(wires.word(m,s) for m,s in zip(future.older,words))
            ts=tuple(tables(words[pos],amt,self.n)
                     for pos,amt in zip((0,1,0),future.frame.amounts))
            new_wait=future,ts
            sample=1,k1,words,raw
        overlay(self.bank,write)
        self.first_slot=new_first
        self.wait,self.ready=new_wait,waiting
        self.tail,self.delayed=tail,delay

        front=entered=None
        if ready is not None:
            f, base=ready
            assert old_first   # raw lane 1 for the successor is scheduled at this same edge
            successor=old_first[0].frame
            if first_phase:
                assert wires.future==f.frame and f.prior==matches(wires.frame.keys,f.frame.keys)
                entered=wires.new_tables(f.prior,base)
            else:
                entered=base
            front=stage_a(f.frame,entered,successor,self.cut,self.mg)
        if self.front is not None:
            assert not first_phase
            self.held,self.phase=self.front,1
        else:
            self.phase=2 if first_phase else 0
        self.front=front
        return Tap(out,commit,sample,entered,write)

    def logical(self):
        words=self.bank.copy()
        overlay(words,self.delayed)
        return tuple(words)

    def pending(self):
        frames=[]
        if self.phase==1:
            frames.append(self.held.frame)
        if self.front is not None:
            frames.append(self.front.frame)
        frames.extend(item[0].frame for item in (self.ready,self.wait,self.first_slot) if item)
        frames.extend(item.frame for item in self.queue if item is not None)
        return [s for f in frames for s in f.slots if s is not None]+(
            [self.first] if self.first is not None else [])


def verify(initial, inputs, w, P, policy, cut=None, keep=False):
    m=OneGroupBank(initial,w,P,policy,cut)
    inp=tuple(inputs)+(None,)*(m.latency+2)
    words,truth,bits=list(initial),[tuple(initial)],[]
    for s in inp:
        bits.append(sequential(words,s))
        truth.append(tuple(words))
    committed=0
    taps=[]
    for k,req in enumerate(inp):
        before=tuple(m.bank)
        v=m.tick(req)
        if v.write is not None:
            assert before[v.write[0]]!=v.write[1]
        j=k-m.latency
        assert v.out==(bits[j] if j>=0 else None)
        if j>=0 and j%2==0:
            assert v.commit==inp[j:j+2]
            committed=j+2
        else:
            assert v.commit is None
        assert m.logical()==truth[committed]

        early=k-(P-2)
        late=k-(P-1)
        enter=k-(P+1)
        if early>=0 and early%2==0:
            f=prepare(inp[early:early+2],m.mask+1)
            assert v.read[:3]==(0,f.keys[0],(truth[max(0,early-4)][f.keys[0]],))
        elif late>=0 and late%2==0:
            f=prepare(inp[late:late+2],m.mask+1)
            old=tuple(truth[max(0,late-2)][idx] for idx in f.keys)
            assert v.read[:3]==(1,f.keys[1],old)
        else:
            assert v.read is None
        if enter>=0 and enter%2==0:
            f=prepare(inp[enter:enter+2],m.mask+1)
            wanted=tuple(tables(truth[enter][f.keys[pos]],amt,m.n)
                         for pos,amt in zip((0,1,0),f.amounts))
            assert v.start==wanted
        else:
            assert v.start is None

        pending=m.pending()
        assert pending==[s for s in inp[committed:k+1] if s is not None]
        decoded=list(m.logical())
        for slot in pending:
            sequential(decoded,slot)
        assert tuple(decoded)==truth[k+1]
        if keep:
            taps.append(v)
    assert m.delayed is None and tuple(m.bank)==truth[-1]
    return taps


def direct_tables():
    observations=0
    for x,d,t,b in product(range(4),range(4),range(4),range(2)):
        r=table(x,d)
        assert r.P==(x==d) and r.G==(x<d)
        s=(x-d-b)&3
        assert r.word(b)==s
        future=tuple(table(r.word(c),t) for c in (0,1))
        assert future[b]==table(s,t)==lut4_transfer(r.D0,t,b)
        assert r.P==(r.D0==0)
        observations+=1
    for w in range(1,7):
        n=(w+1)//2
        h=(n-1).bit_length()
        for s,d,b in product(range(1<<w),range(1<<w),(0,1)):
            u=tables(s,d,n)
            g=sum(t.G<<i for i,t in enumerate(u))
            p=sum(t.P<<i for i,t in enumerate(u))
            G,P=prefix(g,p,0,h,(1<<n)-1)
            chain=(G<<1) | (b & 1)
            # If admitting external borrow=1, propagate it at every all-P prefix.
            if b:
                chain |= P<<1
            out=sum(t.word((chain>>i)&1)<<(2*i) for i,t in enumerate(u))&((1<<w)-1)
            assert out==(s-d-b)&((1<<w)-1)
            assert bool(((G | (P if b else 0)) >> (n-1))&1)==(s<d+b)
            observations+=1
    return observations


def main():
    print(f"PASS: {direct_tables():,} direct 2-bit/whole-word transfer observations",flush=True)
    options=(None,*(Request(k,a) for k,a in product(range(2),range(2))))
    n=0
    for inp in product(options,repeat=6):
        verify((1,1),inp,1,4,"arbitrary")
        n+=1
    for init,inp,mode in product(product(range(2),repeat=2),product(options,repeat=3),POLICIES):
        verify(init,inp,1,4,mode)
        n+=1
    print(f"PASS: {n:,} exhaustive small cycle/policy cases",flush=True)
    rng=Random(0x20404)
    count=0
    for w,k,P,mode in product((3,32,64,65),(1,3,9),(4,6),POLICIES):
        init=tuple(rng.randrange(1<<w) for _ in range(k))
        seq=tuple(None if rng.randrange(8)==0 else Request(
            rng.randrange(k),rng.randrange(1 << (2 if i%2 else w+2))) for i in range(129))
        verify(init,seq,w,P,mode)
        count+=len(seq)
    verify((1<<63,),(Request(0,1) for _ in range(4001)),64,4,"old")
    # Pair 3 early lane 0 is sampled at C0+1, with old W0 already resident
    # and older W1 still pending. Old-data macro returns the stale 4.
    s=(Request(0,1),Request(1,2),None,None,None,None,Request(1,3),None)
    witness=verify((2,4),s,3,4,"old",keep=True)
    assert witness[8].read==(0,1,(2,),4) and witness[8].write==(1,2)
    print(f"PASS: {count:,} randomized slots, 4,001 W64 same-key, and exact older-W1 collision witness")
    print("Cycle and Boolean model only; no RTL or FPGA timing claim.")


if __name__=="__main__":
    main()
