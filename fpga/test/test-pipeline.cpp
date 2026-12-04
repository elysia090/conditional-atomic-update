#include "Vca_stripe_ingress.h"
#include "svdpi.h"
#include <array>
#include <cstdint>
#include <fstream>
#include <iostream>
#include <random>
#include <stdexcept>
#include <string>

constexpr unsigned keys = 8192;
struct Edges { int calls{}, read{}, write{}, rk{}, wk{}, data{}; };
struct Plane {
    std::array<uint8_t,keys> rows{};
    Edges event{};
    uint8_t sample{};
    bool ready{};
};
std::array<Plane,32> planes;
unsigned poisoned{};
void require(bool p,const char* why) { if (!p) throw std::runtime_error(why); }

extern "C" int make_ram(const svBitVecVal *image, const char *scope) {
    std::string name(scope);
    const auto pos=name.rfind("ram_");
    require(pos!=std::string::npos,"missing native plane instance");
    const unsigned i=std::stoul(name.substr(pos+4));
    require(i<32 && !planes[i].ready,"duplicate or invalid native plane");
    auto bit=[image](int offset){ return (image[offset/32]>>(offset%32))&1; };
    auto& p=planes[i];
    for (unsigned k=0;k<keys;++k) {
        const unsigned lane=k%8;
        const unsigned base=(k/128)*320+((k/8)%16)*20+2*lane+(lane>=4);
        p.rows[k]=bit(base)+2*bit(base+1);
    }
    p.ready=true;
    return i;
}

extern "C" int clock_ram(int i, svBit read, svBit write, int rk, int wk, int data) {
    auto& p=planes.at(i);
    require(p.ready && unsigned(rk)<keys && unsigned(wk)<keys && unsigned(data)<4,"RAM pins");
    const int out=p.sample; // B OUTREG exposes the preceding latched read.
    p.event={p.event.calls+1,read,write,rk,wk,data};
    if (read) {
        // A collision is unsupported. Give the design no useful returned value.
        const bool collision=write && rk==wk;
        if (collision) ++poisoned;
        p.sample=collision ? ((~p.rows[rk])&3) : p.rows[rk];
    }
    if (write) p.rows[wk]=data;
    return out;
}

uint64_t physical_complement(unsigned key) {
    uint64_t h=0;
    for (unsigned i=0;i<32;++i) {
        require(planes[i].ready,"missing initialized EBR");
        h|=uint64_t(planes[i].rows[key])<<(2*i);
    }
    return h;
}

struct Request { bool valid{}; unsigned key{}; uint64_t amount{}; };
struct Ticket { Request req{}; bool success{}; uint64_t next{}; };
struct Trace {
    Vca_stripe_ingress dut;
    std::array<uint64_t,keys> logical{}, committed{};
    std::array<Ticket,3> ages{};
    Request producer{};
    unsigned cycles{}, writes{}, accepted{}, rejected{}, zero{}, reads{}, clashes{}, zero_forward{}, adjacent_success{}, adjacent_failure{}, discarded{};
    explicit Trace(const char *file) {
        std::ifstream in(file);
        std::string s;
        for (auto& row : logical) {
            require(bool(in>>s) && s.size()==16,"balance image shape");
            row=std::stoull(s,nullptr,16);
        }
        require(!(in>>s),"extra rows");
        committed=logical;
        dut.clk=0; dut.reset=1; dut.slot_valid=0; dut.slot_key=0; dut.slot_amount=0;
        dut.eval();
        for (unsigned k=0;k<keys;++k)
            require(physical_complement(k)==~logical[k],"wrong native initial balance");
        cycle({},true);
        cycle({},true);
    }
    void cycle(Request ext={}, bool reset=false) {
        const auto req=producer;
        auto pending=ages;
        const auto to_write=pending[2];
        const auto to_reply=pending[1];
        const bool we=!reset && to_write.success && to_write.req.amount!=0;
        const bool bypass=!reset && req.valid && to_write.success && req.key==to_write.req.key;
        const bool re=!reset && req.valid && !bypass;
        const bool want_valid=!reset && to_reply.req.valid;
        const bool want_ok=!reset && to_reply.success;

        dut.clk=0;
        dut.reset=reset;
        dut.slot_valid=ext.valid;
        dut.slot_key=ext.key;
        dut.slot_amount=ext.amount;
        dut.eval();
        for (auto& p:planes) p.event={};
        dut.clk=1;
        dut.eval();
        require(bool(dut.result_valid)==want_valid && bool(dut.result)==want_ok,
                "wrong e2 response (after one external producer edge)");
        for (const auto& p:planes) {
            const auto& e=p.event;
            require(e.calls==1 && bool(e.read)==re && bool(e.write)==we,"wrong physical 1R1W enables");
            if (re) require(unsigned(e.rk)==req.key,"wrong physical read key");
            if (we) require(unsigned(e.wk)==to_write.req.key,"wrong e3 write key");
        }
        require(!poisoned,"actual unsupported read/write collision");
        ++cycles;
        if (reset) {
            for (const auto& t:pending) if (t.success && t.req.amount) ++discarded;
            logical=committed;
            ages={}; producer={};
        } else {
            if (we) {
                ++writes;
                committed[to_write.req.key]=to_write.next;
                require(physical_complement(to_write.req.key)==~to_write.next,"wrong e3 write data");
            }
            reads+=re;
            if (bypass && we) ++clashes;
            if (bypass && !we) ++zero_forward;
            Ticket current{req};
            if (req.valid) {
                current.success=logical[req.key]>=req.amount;
                current.next=logical[req.key];
                if (current.success) {
                    current.next-=req.amount;
                    logical[req.key]=current.next;
                    ++accepted;
                    if (!req.amount) ++zero;
                } else ++rejected;
                if (pending[0].req.valid && pending[0].req.key==req.key) {
                    adjacent_success+=pending[0].success;
                    adjacent_failure+=!pending[0].success;
                }
            }
            ages={current,pending[0],pending[1]};
            producer=ext;
        }
    }
    void drain() {
        for (int i=0;i<6;++i) cycle();
        for (unsigned k=0;k<keys;++k)
            require(physical_complement(k)==~logical[k] && logical[k]==committed[k],"wrong final row");
    }
    ~Trace() { dut.final(); }
};

int main(int argc,char**argv) {
    if (argc!=3) return 2;
    Verilated::commandArgs(argc,argv);
    Trace t(argv[1]);
    if (std::string(argv[2])=="no-poke") {
        for (unsigned k=0;k<keys;++k) {
            t.cycle({true,k,t.logical[k]});
            t.cycle({true,k,1});
            t.cycle({true,k,0});
        }
        t.drain();
        require(t.accepted==2*keys && t.rejected==keys,"incomplete no-poke traffic");
        std::cout<<"PASS no-poke: "<<t.cycles-2<<" external slots, all "<<keys<<" live rows\n";
        return 0;
    }
    require(std::string(argv[2])=="traffic","expected traffic or no-poke");
    // Force a real pending debit at reset. The scoreboard rolls back only
    // work not yet written to the physical RAM, then resumes on the same key.
    t.cycle({true,5,1}); t.cycle(); t.cycle({},true);
    // Directed age-three collisions and accepted-zero snapshots.
    for (unsigned i=0;i<16;++i) {
        t.cycle({true,100+i,1}); t.cycle({true,23,0}); t.cycle();
        t.cycle({true,100+i,1});
    }
    for (unsigned i=0;i<50;++i) {
        t.cycle({true,42,1}); t.cycle({true,42,UINT64_MAX}); t.cycle({true,42,0});
    }
    std::mt19937_64 rng(0x8eeb4266522ea962ULL);
    unsigned prev=0;
    for (unsigned i=0;i<20000;++i) {
        const unsigned key=(i%5<=2 ? prev : i%5==3 ? rng()%8 : rng()%keys);
        const uint64_t s=t.logical[key];
        const uint64_t a[]={0,1,UINT64_MAX,s,s+1,s/2,s/4,rng()};
        t.cycle({i%31!=30,key,a[i%8]}, i%919==918);
        prev=key;
    }
    t.drain();
    require(t.discarded>0 && t.clashes>0 && t.zero_forward>0 && t.adjacent_success>0 &&
            t.adjacent_failure>0 && t.zero>0 && t.rejected>0 && t.reads>0 && t.writes>0,
            "missing reset/alias/zero/read/write coverage");
    std::cout<<"PASS traffic: "<<t.cycles<<" slots, "<<t.writes<<" writes, "
             <<t.clashes<<" avoided overlaps, "<<t.zero_forward<<" zero forwards, "
             <<t.discarded<<" reset-discarded pending debits, all "<<keys<<" rows\n";
}
