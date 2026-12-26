// HPS-driven 68030 boot test with original test instructions.
#include "Vboot.h"
#include <algorithm>
#include <iostream>
#include <stdexcept>
#include <vector>
using namespace std;

static void run(Vboot &b, int n) {
    for(int i=0;i<n;++i) {
        b.clk=0; b.eval();
        b.clk=1; b.k=!b.k; b.eval();
    }
}

static void word(Vboot &b, unsigned w) {
    b.word=w;
    b.strobe=1; run(b,1);
    b.strobe=0; run(b,5);
    int timeout=100;
    while(b.waiting && timeout--) run(b,1);
    if(b.waiting) throw runtime_error("ioctl_wait timeout");
}

static void finish(Vboot &b) {
    b.fp=0; b.uio=0; run(b,6);
}

static void transfer(Vboot &b,const vector<uint16_t> &rom) {
    b.fp=1; word(b,0x55); word(b,0); finish(b);
    b.fp=1; word(b,0x53); word(b,1); finish(b);
    b.fp=1; word(b,0x54);
    for(auto w:rom) word(b,(w>>8)|(w<<8));
    finish(b);
    b.fp=1; word(b,0x53); word(b,0); finish(b);
}

static void status(Vboot &b,unsigned cfg) {
    b.uio=1; word(b,0x1e); word(b,cfg&0xffff); word(b,cfg>>16);
    for(int i=2;i<8;i++) word(b,0);
    finish(b);
}

static void frame(Vboot &b,int height) {
    int w=0,h=0,frames=0;
    for(int i=0;i<3500000;i++) {
        bool prev=b.vs;
        run(b,1);
        if(!prev && b.vs) {
            if(frames++ && h==height) {
                if(b.underflow) throw runtime_error("underflow "+to_string(b.underflow));
                cout<<"PASS 640x"<<height<<" active raster, zero underflows"<<endl;
                return;
            }
            h=0;
        }
        if(!b.pixel) continue;
        if(b.de) ++w;
        else if(w) {
            if(frames && w!=640) throw runtime_error("video width "+to_string(w));
            w=0; ++h;
        }
    }
    throw runtime_error("video height or sync");
}

int main(int argc, char **argv) {
    Verilated::commandArgs(argc,argv);
    Vboot b;
    b.reset=1; run(b,64); b.reset=0;
    status(b,3<<10);
    b.uio=1; word(b,0x1d);
    for(int i=0;i<4;i++) word(b,0);
    finish(b);
    b.uio=1; word(b,0x1c); word(b,32); finish(b);
    transfer(b,{0xdead,0xbeef});
    run(b,70000);
    if(b.running || b.loaded) throw runtime_error("short ROM accepted");
    vector<uint16_t> rom(262144,0x4e71);
    rom[0]=0x003f; rom[1]=0xf000;
    rom[2]=0x4000; rom[3]=0x0100;
    vector<uint16_t> code={
        0x23fc,0x1234,0x5678,0x0010,0x0000, // longword in A
        0x13fc,0x00ab,0x0010,0x0000,        // replace first byte
        0x2039,0x0010,0x0000,               // A to D0
        0x23c0,0x0400,0x0100,               // D0 to B
        0x2039,0x0400,0x0100,               // B to D0
        0x23c0,0x0010,0x0004,               // D0 back to A
        0x23fc,0x11a1,0x0001,0x003f,0xfffc, // end of first 4 MiB in A
        0x23fc,0x11b1,0x0001,0x043f,0xfffc, // and B
        0x23fc,0x22a2,0x0002,0x00ff,0xfffc, // 16 MiB end, or 4 MiB alias
        0x23fc,0x22b2,0x0002,0x04ff,0xfffc,
        0x1039,0x5002,0x6010,               // monitor sense
        0x0800,0x0003,0x660a,               // bit 3 selects Portrait
        0x13fc,0x0003,0x5002,0x6010,        // RGB 8 bpp
        0x6008,
        0x13fc,0x0002,0x5002,0x6010,        // Portrait 4 bpp
        0x60fe
    };
    copy(code.begin(),code.end(),rom.begin()+128);
    transfer(b,rom);
    if(!b.loaded) throw runtime_error("full ROM rejected");
    for(unsigned i=0;i<rom.size();i++) {
        b.inspect=i; b.eval();
        if(b.rom!=rom[i]) throw runtime_error("ROM mismatch at "+to_string(i));
    }
    cout<<"PASS short ROM rejected and all 262144 ROM words checked"<<endl;
    for(unsigned cfg : {3,2,1,0}) {
        const unsigned ram[]={12,8,10,15};
        unsigned s=(cfg<<10) | (cfg==2 ? 0x9000 : 0);
        status(b,s|1); run(b,100); status(b,s);
        run(b,110000);
        if(b.overlay || !b.running || b.ramcfg!=ram[cfg] || b.portrait!=(cfg==2)) {
            cerr<<"running "<<int(b.running)<<" RAM "<<int(b.ramcfg)<<" PC "<<hex<<b.addr<<endl;
            throw runtime_error("reset, overlay or status");
        }
        b.inspect=0x100000/4; b.eval();
        if(b.ram_a!=0xab345678) {
            cerr<<hex<<"A "<<b.ram_a<<" CPU "<<b.addr<<endl;
            throw runtime_error("longword or byte write");
        }
        b.inspect=0x100004/4; b.eval();
        if(b.ram_a!=(cfg>=2 ? 0xab345678 : 0xffffffff))
            throw runtime_error("bank B read or empty socket");
        const bool large=cfg==3 || cfg==0;
        b.inspect=0x3ffffc/4; b.eval();
        if(b.ram_a!=(large ? 0x11a10001 : 0x22a20002))
            throw runtime_error("bank A alias");
        if(cfg>=2 && b.ram_b!=(large ? 0x11b10001 : 0x22b20002))
            throw runtime_error("bank B alias");
        b.inspect=0xfffffc/4; b.eval();
        if(large && b.ram_a!=0x22a20002) throw runtime_error("bank A last word");
        if(cfg==3 && b.ram_b!=0x22b20002) throw runtime_error("bank B last word");
        if(b.depth!=(cfg==2?2:3)) throw runtime_error("colour depth");
        cout<<"PASS 68030 boot and RAM setting "<<cfg<<endl;
        if(cfg==3) frame(b,480);
        if(cfg==2) {
            frame(b,870);
            frame(b,870);
            if(!b.fb || b.rot_writes<640*109) throw runtime_error("rotation");
            cout<<"PASS portrait rotation, "<<b.rot_writes<<" DDR writes"<<endl;
        }
    }
    b.final();
}
