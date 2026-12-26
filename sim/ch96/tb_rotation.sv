`timescale 1ns/1ps
// Use the real port wiring, rotator and DDR arbiter. The synthetic pattern
// distinguishes swaps within a word, row/column errors and stale frames.
module tb_rotation;
    reg clk_sys=0, clk_vid=0, pll_locked=0;
    always #10 clk_sys=!clk_sys;
    always #8.75 clk_vid=!clk_vid;
    wire CLK_50M=clk_sys, portrait=1, machine_reset_n=pll_locked;
    reg [1:0] bank_b=0;
    wire sdram_ready, mem_ack, mem_soon, v_ack, dl_ack, dk_ack;
    wire DDRAM_CLK, IICI_PORTRAIT;
    wire [15:0] SDRAM_DQ;
    wire [12:0] SDRAM_A;
    wire [1:0] SDRAM_BA;
    wire SDRAM_CLK, SDRAM_CKE, SDRAM_DQML, SDRAM_DQMH;
    wire SDRAM_nWE, SDRAM_nCAS, SDRAM_nRAS, SDRAM_nCS;
    wire PSRAM_SCLK, PSRAM2_SCLK, PSRAM_CE_N, PSRAM2_CE_N;
    wire [3:0] PSRAM_SIO_IN=0, PSRAM2_SIO_IN=0;
    wire [3:0] PSRAM_SIO_OUT, PSRAM_SIO_OE, PSRAM2_SIO_OUT, PSRAM2_SIO_OE;
    wire [24:0] mem_addr=0, v_addr=0;
    wire [31:0] mem_rdata, v_rdata;
    wire [31:0] mem_wdata=0;
    wire [3:0] mem_be=0;
    wire mem_req=0, mem_we=0, mem_burst=0, v_req=0;
    wire [23:0] dl_addr=0, dk_addr=0;
    wire dl_req=0, dk_req=0, dk_we=0;
    wire [15:0] dl_data=0, dk_wdata=0;
    wire [15:0] dk_rdata;
    wire [31:0] FB_BASE;
    wire FB_EN, overrun;
    wire [28:0] DDRAM_ADDR;
    wire [63:0] DDRAM_DIN;
    wire [63:0] DDRAM_DOUT=0;
    wire [7:0] DDRAM_BE, DDRAM_BURSTCNT;
    wire DDRAM_DOUT_READY=0;
    wire DDRAM_RD, DDRAM_WE;
    reg [15:0] clocks=0;
    wire DDRAM_BUSY=clocks[4:0]<6 || clocks[10:0]<80;
    `include "rtl/ch96/iici_ports.vh"

    reg de=0, blank=0, cw=1, direction=1, out_vbl=0;
    reg [7:0] grey=0;
    iici_rotate rotate(.clk(clk_vid),.ce(1'b1),.de(de),.vblank(blank),.grey(grey),
        .enable_in(1'b1),.cw_in(direction),.FB_LL(1'b0),.FB_VBL(out_vbl),
        .FB_EN(FB_EN),.FB_BASE(old_fb_base),.DDRAM_BUSY(rot_busy),
        .DDRAM_ADDR(old_rot_addr),.DDRAM_DIN(rot_din),.DDRAM_WE(rot_we),.overrun(overrun));

    function automatic [7:0] pattern(input integer x,y,frame_id);
        pattern=13*x+37*y+(x>>8)+3*(y>>8)+59*frame_id;
    endfunction
    integer total=0, words=0, slot=-1, row, col, lane, x, y, frame_id=0;
    integer stalls=0, backpressure=0, last_slot=-1;
    localparam BASE=32'h1e960000, STEP=32'h00200000;
    wire [31:0] physical={DDRAM_ADDR,3'b000};
    always @(posedge clk_sys) begin
        clocks<=clocks+1;
        if(DDRAM_RD || |ps_rd || |ps_we || overrun) $fatal(1,"unexpected access or overrun");
        if(rot_busy && rot_we) backpressure<=backpressure+1;
        if(DDRAM_WE && DDRAM_BUSY) stalls<=stalls+1;
        if(DDRAM_WE && !DDRAM_BUSY) begin
            if(words==0) begin
                slot=(physical-BASE)/STEP;
                if(slot<0 || slot>2 || slot==last_slot) $fatal(1,"invalid buffer %d",slot);
            end
            row=cw ? words%640 : 639-words%640;
            col=cw ? 108-words/640 : words/640;
            if(physical!==BASE+STEP*slot+880*row+8*col || DDRAM_BE!==8'hff || DDRAM_BURSTCNT!==1)
                $fatal(1,"invalid strip address %h for word %d",physical,words);
            for(lane=0;lane<8;lane=lane+1) if(col*8+lane<870) begin
                x=cw ? row : 639-row;
                y=cw ? 869-col*8-lane : col*8+lane;
                if(DDRAM_DIN[8*lane+:8]!==pattern(x,y,frame_id))
                    $fatal(1,"bad pixel (%d,%d) in frame %d",x,y,frame_id);
                total=total+1;
            end
            words=words+1;
        end
    end

    task tick;
        @(negedge clk_vid);
    endtask
    integer i,j;
    initial begin
        force calibrated=0; // No add-on. Bank A and video must still work.
        repeat(10) tick;
        pll_locked=1;
        repeat(5) tick;
        if(sdram_ready!==1) $fatal(1,"DDR-only startup blocked");
        bank_b=3;
        repeat(5) tick;
        if(sdram_ready!==0) $fatal(1,"bank B available before calibration");
        bank_b=0;
        blank=1;
        repeat(100) tick;
        for(frame_id=0;frame_id<2;frame_id=frame_id+1) begin
            blank=0;
            repeat(10) tick;
            for(j=0;j<870;j=j+1) begin
                de=1;
                for(i=0;i<640;i=i+1) begin
                    grey=pattern(i,j,frame_id); tick;
                end
                de=0; repeat(192) tick;
            end
            // Select the next direction ahead of the vertical blank edge.
            // Keep the scoreboard on the previous frame until the FIFO drains.
            direction=1'b0;
            repeat(6) tick;
            blank=1;
            repeat(8000) tick;
            if(words!=640*109) $fatal(1,"missing strip, %d words",words);
            last_slot=slot;
            blank=0; repeat(4) tick;
            out_vbl=1; repeat(4) tick;
            if(FB_EN!==1 || FB_BASE!==BASE+STEP*slot) $fatal(1,"scaler selected %h",FB_BASE);
            out_vbl=0; cw=0; words=0;
        end
        if(total!=2*640*870 || stalls==0 || backpressure==0) $fatal(1,"coverage");
        $display("PASS both rotations, %0d pixels, %0d stalled cycles, PSRAM absent",total,stalls);
        $finish;
    end
    initial #40000000 $fatal(1,"timeout");
endmodule
