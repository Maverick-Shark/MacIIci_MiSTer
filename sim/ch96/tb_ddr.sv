`timescale 1ns/1ps
module tb_ddr;
    reg clk=0, running=1, m_req=0, m_we=0, m_burst=0, m_rom=0;
    reg [21:0] m_addr, v_addr;
    reg [3:0] m_be;
    reg [31:0] m_wdata;
    wire [31:0] m_rdata, v_rdata;
    wire m_ack, v_ack, dl_ack, dk_ack, rot_take;
    reg v_req=0, dl_req=0, dk_req=0, dk_we=0, rot_req=0;
    reg [17:0] dl_addr;
    reg [15:0] dl_data, dk_wdata;
    reg [23:0] dk_addr;
    wire [15:0] dk_rdata;
    reg [28:0] rot_addr;
    reg [63:0] rot_data;
    reg DDRAM_BUSY=0, DDRAM_DOUT_READY=0;
    reg [63:0] DDRAM_DOUT;
    wire [63:0] DDRAM_DIN;
    wire [28:0] DDRAM_ADDR;
    wire [7:0] DDRAM_BE, DDRAM_BURSTCNT;
    wire DDRAM_RD, DDRAM_WE;
    iici_ddr dut(.*);
    always #10 clk=!clk;
    task tick;
        @(negedge clk);
    endtask
    localparam RAM='h1ee00000/8, ROM='h1fe00000/8, DISK='h1fe80000/8, ROT='h1e960000/8;
    reg [63:0] mem[0:4194303];
    reg [28:0] next_beat;
    reg [7:0] beats=0;
    wire [110:0] cmd={DDRAM_ADDR,DDRAM_BE,DDRAM_DIN,DDRAM_BURSTCNT,DDRAM_WE,DDRAM_RD};
    reg [110:0] blocked;
    reg held=0;
    integer n=0, stalls=0, commands=0;
    always @(posedge clk) begin
        DDRAM_BUSY<=$urandom_range(0,2)!=0;
        DDRAM_DOUT_READY<=0;
        if(held && cmd!==blocked) $fatal(1,"unstable stalled command");
        held<=(DDRAM_RD || DDRAM_WE) && DDRAM_BUSY;
        blocked<=cmd;
        if(held) stalls<=stalls+1;
        if(beats && $urandom_range(0,1)) begin
            DDRAM_DOUT_READY<=1;
            DDRAM_DOUT<=mem[next_beat[21:0]];
            next_beat<=next_beat+1;
            beats<=beats-1;
        end
        if(!DDRAM_BUSY && (DDRAM_RD || DDRAM_WE)) begin
            commands<=commands+1;
            if(beats || (DDRAM_RD && DDRAM_WE) || DDRAM_ADDR<ROT || DDRAM_ADDR>='h1fff0000/8)
                $fatal(1,"bus violation %h",DDRAM_ADDR);
            if(DDRAM_RD) begin
                beats<=DDRAM_BURSTCNT;
                next_beat<=DDRAM_ADDR;
            end else begin
                if(DDRAM_BURSTCNT!=1) $fatal(1,"write length");
                for(n=0;n<8;n=n+1)
                    if(DDRAM_BE[n]) mem[DDRAM_ADDR[21:0]][8*n+:8]<=DDRAM_DIN[8*n+:8];
            end
        end
    end
    task automatic cpu(input [21:0] a,input [3:0] lanes,input [31:0] data,input rom, line);
        integer i;
        reg [31:0] expected;
        begin
            m_req=1; m_we=|lanes; m_be=lanes; m_wdata=data;
            m_addr=a; m_rom=rom; m_burst=line;
            tick; m_req=0; m_addr='x; m_be='x; m_wdata='x;
            for(i=0;i<(line?4:1);i=i+1) begin
                while(!m_ack) tick;
                expected=line ? (data | ((a+i)&3)) : data;
                if(!lanes && m_rdata!==expected)
                    $fatal(1,"CPU %h beat %d got %h expected %h",a,i,m_rdata,expected);
                tick;
            end
            if(m_ack) $fatal(1,"extra CPU ack");
        end
    endtask
    task automatic video(input [21:0] a,input [31:0] base);
        integer j;
        begin
            v_addr=a; v_req=1; tick; v_req=0; v_addr='x;
            while(!v_ack) tick;
            for(j=0;j<8;j=j+1) begin
                if(!v_ack || v_rdata!==base+j) $fatal(1,"RBV %d got %h",j,v_rdata);
                tick;
            end
            if(v_ack) $fatal(1,"extra video beat");
        end
    endtask
    task automatic download(input [17:0] a,input [15:0] d);
        begin
            dl_req=1; dl_addr=a; dl_data=d;
            while(!dl_ack) tick;
            repeat(2) tick;
            dl_req=0; tick;
            if(dl_ack) $fatal(1,"ROM ack held");
        end
    endtask
    task automatic disk(input [23:0] a,input wr,input [15:0] d);
        begin
            dk_req=1; dk_addr=a; dk_we=wr; dk_wdata=d;
            while(!dk_ack) tick;
            if(!wr && dk_rdata!==d) $fatal(1,"disk %h got %h expected %h",a,dk_rdata,d);
            repeat(2) tick;
            dk_req=0; tick;
            if(dk_ack) $fatal(1,"disk ack held");
        end
    endtask
    task automatic strips;
        integer i;
        begin
            for(i=0;i<256;i=i+1) begin
                rot_req=1; rot_addr=ROT+(i%3)*'h40000+i; rot_data=64'hac01dc00+i;
                @(posedge clk); while(!rot_take) @(posedge clk);
                tick;
            end
            rot_req=0;
        end
    endtask
    integer i,j,k,t;
    reg [31:0] val,pattern;
    initial begin
        repeat(5) tick;
        for(i=0;i<4;i=i+1) download('h3fffc+i,'ha100+i);
        if(mem[(DISK-1)&'h3fffff]!==64'ha100a101a102a103) $fatal(1,"ROM map");
        cpu('h1ffff,0,'ha102a103,1,0);
        cpu('h1fffe,0,'ha100a101,1,0);
        for(i=0;i<8;i=i+1) cpu('h3ffff8+i,15,'hcdff0010+i,0,0);
        video('h3ffff8,'hcdff0010);
        if(mem[(ROM-1)&'h3fffff]!==64'hcdff0016cdff0017) $fatal(1,"RAM map");
        val=0;
        for(i=0;i<2;i=i+1) begin
            cpu(i,15,val,0,0);
            for(j=1;j<=15;j=j+1) begin
                pattern=$urandom;
                for(k=0;k<4;k=k+1) if(j[k]) val[8*k+:8]=pattern[8*k+:8];
                cpu(i,j,pattern,0,0);
                cpu(i,0,val,0,0);
            end
        end
        if(mem[RAM&'h3fffff][31:0]!==val) $fatal(1,"base");
        t=commands;
        disk('h7fffff,1,0); disk('h8b8000,1,0); disk('hffffff,0,'hffff);
        if(commands!=t) $fatal(1,"disk escaped");
        fork
            for(i=0;i<256;i=i+1) cpu('h3ffffc+(i&3),0,'hcdff0014,0,1);
            for(j=0;j<128;j=j+1) video('h3ffff8,'hcdff0010);
            for(k=0;k<128;k=k+1) begin
                disk('h8b7f80+k,1,'h4560+k);
                disk('h8b7f80+k,0,'h4560+k);
            end
            strips();
        join
        while(DDRAM_WE) tick;
        for(i=0;i<256;i=i+1)
            if(mem[(ROT+(i%3)*'h40000+i)&'h3fffff]!==64'hac01dc00+i) $fatal(1,"FIFO %d",i);
        if(mem['h3fdfff]!==64'h45dc45dd45de45df) $fatal(1,"disk map");
        m_req=1; m_we=0; m_burst=1; m_addr=0; tick; m_req=0;
        while(!DDRAM_RD) tick;
        running=0;
        repeat(50) begin tick; if(m_ack) $fatal(1,"reset ack"); end
        running=1;
        cpu('h3ffffc,0,'hcdff0014,0,1);
        $display("PASS DDR map, endian, cache, DMA, disk, rotation, reset, %0d commands, %0d stalls",commands,stalls);
        $finish;
    end
    initial #10000000 $fatal(1,"timeout");
endmodule
