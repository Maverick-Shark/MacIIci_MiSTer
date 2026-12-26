`timescale 1ns/1ps
// Real 50 MHz memory and 400/7 MHz video clocks. Write DMA competes with
// the processor. Force stalls long enough to block a posted write.
module tb_video;
    reg clk=0, clk_vid=0, cpu_en=0, reset_n=0, portrait=0;
    always #10 clk=!clk;
    always #8.75 clk_vid=!clk_vid;
    always @(posedge clk) cpu_en<=!cpu_en;
    reg [31:0] cpu_addr=0, cpu_dout=0;
    reg ecs=0,cpu_as_n=1,cpu_rw_n=1;
    wire [31:0] cpu_din,m_wdata,m_rdata,vid_data,v_rdata;
    wire [1:0] dsack_n;
    wire c16_en,berr,m_req,m_we,m_ack,m_burst,v_req,v_ack,vid_frame,vid_req,vid_ld;
    wire [24:0] m_addr,v_addr;
    wire [3:0] m_be;
    wire [15:0] under;
    reg setup_video=0;
    wire ce_pix,hblank,vblank;
    iici_mdu mdu(.clk(clk),.cpu_en(cpu_en),.reset_n(reset_n),.c16_en(c16_en),
        .cpu_addr(cpu_addr),.ecs(ecs),.cpu_as_n(cpu_as_n),.cpu_rw_n(cpu_rw_n),
        .cpu_fc(3'd5),.cpu_siz(2'b00),.cpu_dout(cpu_dout),.cpu_din(cpu_din),
        .dsack_n(dsack_n),.berr(berr),.cbreq(1'b0),.bank_a(2'd3),.bank_b(2'd0),
        .m_req(m_req),.m_we(m_we),.m_burst(m_burst),.m_addr(m_addr),.m_be(m_be),
        .m_wdata(m_wdata),.m_rdata(m_rdata),.m_ack(m_ack),.m_soon(1'b0),
        .vid_req(vid_req),.vid_frame(vid_frame),.vid_ld(vid_ld),.vid_data(vid_data),
        .v_req(v_req),.v_addr(v_addr),.v_rdata(v_rdata),.v_ack(v_ack));
    iici_rbv rbv(.clk(clk),.clk_vid(clk_vid),.reset_n(reset_n),.c16_en(c16_en),.portrait(portrait),
        .rbv_sel(setup_video),.vdac_sel(1'b0),.strobe(setup_video),.addr(5'h10),.rw(1'b0),
        .wdata(portrait?8'd2:8'd3),.vid_req(vid_req),.vid_frame(vid_frame),.vid_ld(vid_ld),
        .vid_data(vid_data),.ce_pix(ce_pix),.hblank(hblank),.vblank(vblank),.dbg_underflow(under));
    wire [28:0] addr;
    wire [7:0] len,be;
    wire [63:0] wdata;
    wire rd,we;
    reg [31:0] cycles=0;
    reg [7:0] beats=0,delay_count=0;
    wire busy=cycles[9:0]<70 || cycles[4:0]<4;
    wire valid=beats!=0 && !delay_count;
    iici_ddr ddr(.clk(clk),.running(reset_n),.m_req(m_req),.m_we(m_we),.m_burst(m_burst),
        .m_rom(m_addr[24:21]==3),.m_addr(m_addr[21:0]),.m_be(m_be),.m_wdata(m_wdata),
        .m_rdata(m_rdata),.m_ack(m_ack),.v_req(v_req),.v_addr(v_addr[21:0]),
        .v_rdata(v_rdata),.v_ack(v_ack),.dl_req(1'b0),.dk_req(1'b0),
        .rot_req(portrait && reset_n),.rot_addr(29'h3d2c000),.rot_data(64'd0),
        .DDRAM_BUSY(busy),.DDRAM_DOUT_READY(valid),.DDRAM_DOUT(64'h0123456789abcdef),
        .DDRAM_ADDR(addr),.DDRAM_BURSTCNT(len),.DDRAM_DIN(wdata),.DDRAM_BE(be),.DDRAM_RD(rd),.DDRAM_WE(we));
    integer written=0,queued=0,issued=0;
    always @(posedge clk) begin
        cycles<=cycles+1;
        if(!reset_n) begin written<=0; queued<=0; issued<=0; end
        else begin
            if(berr) $fatal(1,"bus error");
            if(mdu.m_hold) queued<=queued+1;
            if(ecs && !cpu_rw_n) issued<=issued+1;
            if(we && !busy && addr>='h1ee00000/8) begin
                if(wdata!=={2{written}} || addr!==('h1ef00000/8+written/2) ||
                    be!==(written%2 ? 8'h0f : 8'hf0)) $fatal(1,"write %d got %h at %h",written,wdata,addr);
                written<=written+1;
            end
        end
        if(delay_count) delay_count<=delay_count-1;
        if(valid) beats<=beats-1;
        if(rd && !busy) begin
            if(beats) $fatal(1,"read overlap");
            beats<=len; delay_count<=8;
        end
    end
    task tick;
        @(negedge clk);
    endtask
    task automatic cycle(input [31:0] a,d,input read_cycle);
        begin
            while(!cpu_en) tick;
            cpu_addr=a; cpu_dout=d; cpu_rw_n=read_cycle;
            cpu_as_n=0; ecs=1; tick; ecs=0;
            while(dsack_n!==0) tick;
            cpu_as_n=1; repeat(3) tick;
        end
    endtask
    integer pixels=0;
    always @(negedge clk_vid) if(reset_n && ce_pix && !hblank && !vblank) pixels=pixels+1;
    task automatic test(input mode);
        integer i;
        begin
            reset_n=0; portrait=mode; repeat(100) tick;
            reset_n=1; setup_video=1; tick; setup_video=0;
            pixels=0;
            cycle('h40000000,0,1);
            i=0;
            wait(!vblank); tick;
            while(!vblank) begin
                cycle('h100000+4*i,i,0);
                i=i+1;
            end
            repeat(256) tick;
            if(written!=issued || !queued || !issued) $fatal(1,"writes %d/%d queued %d",written,issued,queued);
            if(under!==0 || pixels!=640*(mode?870:480)) $fatal(1,"pixels %d underflow %d",pixels,under);
            $display("PASS %0d pixels, %0d writes under contention, %0d queued cycles, zero underflow",pixels,written,queued);
        end
    endtask
    initial begin test(0); test(1); $finish; end
    initial #50000000 $fatal(1,"timeout");
endmodule
