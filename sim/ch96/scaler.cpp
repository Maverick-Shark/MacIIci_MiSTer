// Exercise the template scaler before ROM load and across monitor changes.
// Times are in picoseconds. Only rising edges are used by the VHDL.
#include "Vascal.h"
#include <algorithm>
#include <bitset>
#include <cstdint>
#include <iostream>
#include <stdexcept>
using namespace std;

static constexpr unsigned base=0x1e800000, slotSize=0x200000, rotated=0x160000;
static constexpr unsigned stride=880, rows=640, columns=870, burst=256;
static constexpr unsigned burstsPerRow=(columns+burst-1)/burst;
static_assert(rotated+rows*stride+burstsPerRow*burst<=slotSize,
              "last scaler prefetch must fit in the rotation slot");

struct Bench {
    Vascal s;
    uint64_t video=0, hdmi=0, ram=0;
    unsigned edges=0, pixels=0, lines=0, frames=0, phase=0;
    bitset<rows*burstsPerRow> seen[3];
    uint64_t maxRot=0;
    unsigned pending=0, cycles=0, writes=0, reads=0, peak=0, rotatedReads=0;
    bool lastV=false,lastH=false;

    Bench() {
        s.o_ce=0; s.run=s.iauto=1;
        s.mode=8;
        s.format=1;
        s.htotal=2200; s.hsstart=2008; s.hsend=2052; s.hdisp=1920; s.hmax=1919;
        s.vtotal=1125; s.vsstart=1084; s.vsend=1089; s.vdisp=1080; s.vmax=1079;
        s.o_fb_hsize=columns; s.o_fb_vsize=rows; s.o_fb_format=3; s.o_fb_stride=stride;
        s.i_r=s.i_g=s.i_b=0x55;
        s.reset_na=0;
        for(int i=0;i<32;++i) step();
        s.reset_na=1;
        // Main enables scaler output with the first configuration command.
        for(int i=0;i<32;++i) step();
        s.o_ce=1;
    }

    void monitor() {
        if(!lastV && s.o_vs) {
            if(frames && (lines!=1125 || edges!=2200*1125 || pixels!=1920*1080))
                throw runtime_error("output timing");
            frames++;
            pixels=lines=edges=0;
        }
        if(!lastH && s.o_hs) ++lines;
        pixels+=s.o_de;
        lastV=s.o_vs; lastH=s.o_hs;
        ++edges;
        if(edges>2200*1126) throw runtime_error("missing output sync");
    }

    void bridge() {
        s.avl_waitrequest=(++cycles%37)==0;
        s.avl_readdatavalid=pending!=0;
        if(pending) --pending;
        if(s.avl_waitrequest || !(s.avl_read || s.avl_write)) return;
        if(s.avl_burstcount!=16 || s.avl_read==s.avl_write)
            throw runtime_error("invalid Avalon burst");
        uint64_t a=uint64_t(s.avl_address)*16;
        if(a<base || a+burst>base+3*slotSize) {
            cerr<<"address 0x"<<hex<<a<<dec<<" at "<<cycles<<" bridge clocks"<<endl;
            throw runtime_error("outside scaler slots");
        }
        unsigned offset=(a-base)%slotSize;
        if(s.avl_write) {
            if(offset+burst>rotated) throw runtime_error("scaler overwrote rotation storage");
            peak=max(peak,offset+burst);
            ++writes;
        } else {
            pending+=16;
            ++reads;
            if(offset>=rotated) {
                // The scaler preloads lines for vertical filtering. Its final
                // prefetch starts at row 640 and reads four 256-byte bursts.
                unsigned slot=(a-base)/slotSize;
                unsigned row=(offset-rotated)/stride;
                unsigned col=(offset-rotated)%stride;
                if(!s.o_fb_ena || row>rows || col%burst || col/burst>=burstsPerRow)
                    throw runtime_error("invalid rotated line or burst");
                if(row<rows) seen[slot].set(row*burstsPerRow+col/burst);
                maxRot=max(maxRot,a+burst);
                ++rotatedReads;
            }
        }
    }

    bool step() {
        uint64_t now=min({video,hdmi,ram});
        bool inputEdge=video==now, outputEdge=hdmi==now, busEdge=ram==now;
        if(busEdge) { bridge(); ram+=10000; }
        if(inputEdge) video+=17500;
        if(outputEdge) hdmi+=13468;
        s.i_clk=inputEdge; s.o_clk=outputEdge; s.avl_clk=busEdge;
        s.eval();
        if(outputEdge && s.o_ce) monitor();
        s.i_clk=s.o_clk=s.avl_clk=0;
        s.eval();
        return inputEdge;
    }

    void frame(bool portrait) {
        s.format=portrait?0:1;
        int height=portrait?870:480;
        for(int y=0;y<(portrait?918:525);++y) {
            for(int x=0;x<(portrait?832:864);++x) {
                s.i_de=x<640 && y<height;
                s.i_hs=portrait ? (x>=672 && x<752) : (x>=704 && x<768);
                s.i_vs=y>=height+3 && y<height+6;
                do {
                    phase+=portrait?358:189;
                    s.i_ce=phase>=358;
                    if(s.i_ce) phase-=358;
                    while(!step()) {}
                } while(!s.i_ce);
            }
        }
        cout<<"source "<<height<<" detected "<<s.i_hdmax+1<<"x"<<s.i_vdmax+1
            <<" writes "<<writes<<" reads "<<reads<<" peak "<<peak<<endl;
    }
};

int main(int argc,char **argv) {
    Verilated::commandArgs(argc,argv);
    Bench b;
    while(b.frames<2) b.step();
    cout<<"PASS 1920x1080 timing before first video input"<<endl;
    for(bool portrait : {false,true}) {
        b.peak=0;
        for(int i=0;i<3;i++) b.frame(portrait);
        if(b.s.i_hdmax!=639 || b.s.i_vdmax!=(portrait?869:479) ||
           b.peak<(portrait?1280*870:1920*480) || !b.reads)
            throw runtime_error("scaler input geometry");
    }
    b.s.o_fb_ena=b.s.pal_n=1;
    for(unsigned slot=0;slot<3;slot++) {
        b.s.o_fb_base=base+slot*slotSize+rotated;
        // The base is latched at output VS. Allow a complete output frame.
        for(int i=0;i<6 && !b.seen[slot].all();i++) b.frame(true);
        if(!b.seen[slot].all()) {
            cerr<<"slot "<<slot<<" missing "<<b.seen[slot].size()-b.seen[slot].count()<<" bursts"<<endl;
            throw runtime_error("incomplete rotated frame");
        }
        cout<<"PASS slot "<<slot<<" all "<<rows<<" rows"<<endl;
    }
    cout<<"PASS scaler isolation, "<<b.rotatedReads<<" rotation bursts, "
        <<base+3*slotSize-b.maxRot<<" bytes clear of bank A"<<endl;
    b.s.final();
}
