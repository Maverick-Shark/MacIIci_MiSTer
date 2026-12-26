// The MDU interleaves its SDRAM addresses across two chip banks when B
// is fitted. Bit 21 then selects the SIMM bank and bit 23 is offset bit
// 21. ROM is a separate decode and must take precedence over that bit.
wire rom_cycle = mem_addr[24:21] == 4'b0011;
wire bank_b_cycle = !rom_cycle && |bank_b && mem_addr[21];
wire [21:0] bank_offset = {|bank_b ? mem_addr[23] : mem_addr[21],mem_addr[20:0]};
wire ddr_ack, ps_ack;
wire [31:0] ddr_result, ps_result;
assign mem_ack = ddr_ack || ps_ack;
assign mem_rdata = ps_ack ? ps_result : ddr_result;
assign mem_soon = 0; // variable latency, terminate only on actual data
assign DDRAM_CLK = clk_sys;
assign IICI_PORTRAIT = portrait;
assign {SDRAM_DQ, SDRAM_A, SDRAM_BA, SDRAM_CLK, SDRAM_CKE, SDRAM_DQML,
        SDRAM_DQMH, SDRAM_nWE, SDRAM_nCAS, SDRAM_nRAS, SDRAM_nCS} = 'Z;

wire clk_ram, clk_cap, ps_locked, phase_en, updn, phase_done, calibrated;
wire [4:0] cntsel;
(* altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION FORCED_IF_ASYNCHRONOUS" *)
reg [1:0] online = 0;
always @(posedge clk_sys) online <= {online[0],calibrated};
assign sdram_ready = !(|bank_b) || online[1];
ch96_psram_pll pll_psram (
    .refclk(CLK_50M), .clk(clk_ram), .clk_cap(clk_cap), .locked(ps_locked),
    .phase_en(phase_en), .cntsel(cntsel), .updn(updn), .phase_done(phase_done)
);
assign PSRAM_SCLK = clk_ram;
assign PSRAM2_SCLK = clk_ram;
wire [22:0] ps_addr;
wire [3:0] ps_mask;
wire [31:0] ps_data, ps_q;
wire [1:0] ps_ready, ps_rd, ps_we;
ch96_psram phy (
    .clk(clk_ram), .scanclk(CLK_50M), .clk_cap(clk_cap), .pll_locked(ps_locked),
    .phase_en(phase_en), .cntsel(cntsel), .updn(updn), .phase_done(phase_done),
    .calibrated(calibrated), .addr1(ps_addr), .addr2(ps_addr),
    .din1(ps_data[15:0]), .din2(ps_data[31:16]), .ds1(ps_mask[1:0]), .ds2(ps_mask[3:2]),
    .rd(ps_rd), .we(ps_we), .ready(ps_ready), .q1(ps_q[15:0]), .q2(ps_q[31:16]),
    .PSRAM_CE_N(PSRAM_CE_N), .PSRAM_SIO_IN(PSRAM_SIO_IN),
    .PSRAM_SIO_OUT(PSRAM_SIO_OUT), .PSRAM_SIO_OE(PSRAM_SIO_OE),
    .PSRAM2_CE_N(PSRAM2_CE_N), .PSRAM2_SIO_IN(PSRAM2_SIO_IN),
    .PSRAM2_SIO_OUT(PSRAM2_SIO_OUT), .PSRAM2_SIO_OE(PSRAM2_SIO_OE)
);
iici_psram memory (
    .clk(clk_sys), .clk_ram(clk_ram), .calibrated(calibrated), .running(machine_reset_n),
    .req(mem_req && bank_b_cycle), .wr(mem_we), .burst(mem_burst), .word_addr(bank_offset),
    .be(mem_be), .wdata(mem_wdata), .rdata(ps_result), .ack(ps_ack),
    .addr(ps_addr), .mask(ps_mask), .din(ps_data), .rd(ps_rd), .we(ps_we),
    .ready(ps_ready), .q(ps_q)
);

// The rotator runs on the pixel PLL. Queue one immutable command per
// accepted pixel-domain write. Its old address carries the slot and
// 64-bit offset only. Rebase both the writer and the scaler identically.
wire [31:0] old_fb_base;
wire [28:0] old_rot_addr;
wire [63:0] rot_din, rot_data;
wire [1:0] rot_slot;
wire [16:0] rot_offset;
wire rot_we, rot_busy, rot_empty, rot_take;
assign FB_BASE = 32'h1e960000 + {old_fb_base[24:23],21'd0};
wire [28:0] rot_addr = (32'h1e960000 >> 3) + {rot_slot,18'd0} + rot_offset;

dcfifo #(.lpm_width(83), .lpm_numwords(128), .lpm_widthu(7), .lpm_showahead("ON"),
         .intended_device_family("Cyclone V"), .use_eab("ON"),
         .rdsync_delaypipe(4), .wrsync_delaypipe(4)) strips (
    .aclr(!pll_locked), .wrclk(clk_vid), .rdclk(clk_sys),
    .data({old_rot_addr[21:20],old_rot_addr[16:0],rot_din}),
    .wrreq(rot_we && !rot_busy), .wrfull(rot_busy), .rdreq(rot_take),
    .rdempty(rot_empty), .q({rot_slot,rot_offset,rot_data})
);

iici_ddr ddr (
    .clk(clk_sys), .running(machine_reset_n),
    .m_req(mem_req && !bank_b_cycle), .m_rom(rom_cycle), .m_we(mem_we),
    .m_burst(mem_burst), .m_addr(bank_offset), .m_be(mem_be), .m_wdata(mem_wdata),
    .m_rdata(ddr_result), .m_ack(ddr_ack),
    .v_req(v_req), .v_addr(v_addr[21:0]), .v_rdata(v_rdata), .v_ack(v_ack),
    .dl_req(dl_req), .dl_addr(dl_addr[17:0]), .dl_data(dl_data), .dl_ack(dl_ack),
    .dk_req(dk_req), .dk_we(dk_we), .dk_addr(dk_addr), .dk_wdata(dk_wdata),
    .dk_rdata(dk_rdata), .dk_ack(dk_ack),
    .rot_req(!rot_empty), .rot_addr(rot_addr), .rot_data(rot_data), .rot_take(rot_take),
    .DDRAM_ADDR(DDRAM_ADDR), .DDRAM_DIN(DDRAM_DIN), .DDRAM_BE(DDRAM_BE),
    .DDRAM_BURSTCNT(DDRAM_BURSTCNT), .DDRAM_RD(DDRAM_RD), .DDRAM_WE(DDRAM_WE),
    .DDRAM_BUSY(DDRAM_BUSY), .DDRAM_DOUT(DDRAM_DOUT), .DDRAM_DOUT_READY(DDRAM_DOUT_READY)
);
