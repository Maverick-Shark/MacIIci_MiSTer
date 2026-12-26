// Bank A, video DMA, ROM, floppy and rotated frames share the 64-bit HPS
// port. All Avalon addresses are in 8-byte units. The first long in a
// doubleword is in bits 63:32, the first ROM/floppy word in bits 63:48.
module iici_ddr (
    input clk, running,
    input m_req, m_we, m_burst, m_rom,
    input [21:0] m_addr,
    input [3:0] m_be,
    input [31:0] m_wdata,
    output reg [31:0] m_rdata,
    output reg m_ack = 0,
    input v_req,
    input [21:0] v_addr,
    output reg [31:0] v_rdata,
    output reg v_ack = 0,
    input dl_req,
    input [17:0] dl_addr,
    input [15:0] dl_data,
    output reg dl_ack = 0,
    input dk_req, dk_we,
    input [23:0] dk_addr,
    input [15:0] dk_wdata,
    output reg [15:0] dk_rdata,
    output reg dk_ack = 0,
    input rot_req,
    input [28:0] rot_addr,
    input [63:0] rot_data,
    output rot_take,
    input DDRAM_BUSY, DDRAM_DOUT_READY,
    input [63:0] DDRAM_DOUT,
    output reg [28:0] DDRAM_ADDR,
    output reg [7:0] DDRAM_BURSTCNT,
    output reg [63:0] DDRAM_DIN,
    output reg [7:0] DDRAM_BE,
    output DDRAM_RD, DDRAM_WE
);
    localparam [28:0] RAM = 32'h1ee00000 >> 3, ROM = 32'h1fe00000 >> 3,
                      DISK = 32'h1fe80000 >> 3;
    localparam [2:0] NONE=0, VIDEO=1, CPU=2, LOAD=3, FLOPPY=4, ROTATE=5;
    localparam [1:0] IDLE=0, CMD=1, READ=2, SEND=3;
    reg [1:0] state = IDLE;
    reg [2:0] owner, grant;
    reg write_cmd;
    // Neither MDU request is held. Capture both, including simultaneous
    // bank A and RBV cycles. Only one request per port can be outstanding.
    reg cpu_wait = 0, vid_wait = 0, wr, line, rom;
    reg [21:0] cpu_addr, video_addr;
    reg [31:0] data;
    reg [3:0] lanes;
    reg [1:0] turn = 0;
    wire disk_wait = dk_req && !dk_ack;
    wire cpu_waiting = cpu_wait && running;
    always @* begin
        grant = NONE;
        if (vid_wait && running) grant = VIDEO;
        else if (dl_req && !dl_ack) grant = LOAD;
        else if (turn == 0 && cpu_waiting) grant = CPU;
        else if (turn != 2 && disk_wait) grant = FLOPPY;
        else if (rot_req) grant = ROTATE;
        else if (cpu_waiting) grant = CPU;
        else if (disk_wait) grant = FLOPPY;
    end
    assign rot_take = state == IDLE && grant == ROTATE;
    assign DDRAM_RD = state == CMD && !write_cmd;
    assign DDRAM_WE = state == CMD && write_cmd;

    reg [63:0] buffer [0:3];
    reg [1:0] read_index, disk_lane;
    reg [2:0] index, left;
    reg cancelled;
    wire [63:0] beat = buffer[index[2:1]];
    wire [31:0] value = index[0] ? beat[31:0] : beat[63:32];

    always @(posedge clk) begin
        m_ack <= 0;
        v_ack <= 0;
        if (!dk_req) begin
            dk_ack <= 0;
            if (owner == FLOPPY) cancelled <= 1;
        end
        if (!dl_req) dl_ack <= 0;
        if (!running) begin
            cpu_wait <= 0;
            vid_wait <= 0;
            if (owner == CPU || owner == VIDEO) cancelled <= 1;
        end else begin
            if (m_req) begin
                cpu_wait <= 1;
                cpu_addr <= m_addr;
                wr <= m_we;
                rom <= m_rom;
                data <= m_wdata;
                lanes <= m_be;
                line <= m_burst && !m_we;
            end
            if (v_req) begin
                vid_wait <= 1;
                video_addr <= v_addr;
            end
        end
        case (state)
            IDLE: begin
                owner <= grant;
                cancelled <= 0;
                write_cmd <= 0;
                DDRAM_BE <= 8'hff;
                DDRAM_BURSTCNT <= 1;
                read_index <= 0;
                left <= 0;
                if (grant != NONE) state <= CMD;
                case (grant)
                    VIDEO: begin
                        DDRAM_ADDR <= RAM + video_addr[21:1];
                        DDRAM_BURSTCNT <= 4;
                        vid_wait <= 0;
                        left <= 7;
                        index <= 0;
                    end
                    CPU: begin
                        cpu_wait <= 0;
                        turn <= 1;
                        write_cmd <= wr;
                        DDRAM_ADDR <= rom ? ROM + cpu_addr[16:1] :
                            RAM + {cpu_addr[21:2],cpu_addr[1] && !line};
                        DDRAM_DIN <= {2{data}};
                        if (wr) DDRAM_BE <= cpu_addr[0] ? {4'b0,lanes} : {lanes,4'b0};
                        DDRAM_BURSTCNT <= line ? 2 : 1;
                        left <= line ? 3 : 0;
                        index <= {1'b0,line && cpu_addr[1],cpu_addr[0]};
                    end
                    LOAD: begin
                        write_cmd <= 1;
                        DDRAM_ADDR <= ROM + dl_addr[17:2];
                        DDRAM_DIN <= {4{dl_data}};
                        DDRAM_BE <= 8'hc0 >> {dl_addr[1:0],1'b0};
                    end
                    FLOPPY: begin
                        turn <= 2;
                        // Confine malformed images to the disk aperture.
                        // Leave the last 64 KiB for Main's settings.
                        if (dk_addr < 24'h800000 || dk_addr >= 24'h8b8000) begin
                            state <= IDLE;
                            dk_ack <= 1;
                            dk_rdata <= 16'hffff;
                        end else begin
                            write_cmd <= dk_we;
                            DDRAM_ADDR <= DISK + dk_addr[19:2];
                            DDRAM_DIN <= {4{dk_wdata}};
                            disk_lane <= dk_addr[1:0];
                            if (dk_we) DDRAM_BE <= 8'hc0 >> {dk_addr[1:0],1'b0};
                        end
                    end
                    ROTATE: begin
                        turn <= 0;
                        write_cmd <= 1;
                        DDRAM_ADDR <= rot_addr;
                        DDRAM_DIN <= rot_data;
                    end
                    default: ;
                endcase
            end
            CMD: if (!DDRAM_BUSY) begin
                if (!write_cmd) state <= READ;
                else begin
                    state <= IDLE;
                    if (owner == CPU) m_ack <= running && !cancelled;
                    if (owner == LOAD) dl_ack <= dl_req;
                    if (owner == FLOPPY) dk_ack <= dk_req && !cancelled;
                end
            end
            READ: if (DDRAM_DOUT_READY) begin
                buffer[read_index] <= DDRAM_DOUT;
                read_index <= read_index + 1'd1;
                if (owner == FLOPPY) begin
                    dk_rdata <= DDRAM_DOUT[63-disk_lane*16 -: 16];
                    dk_ack <= dk_req && !cancelled;
                    state <= IDLE;
                end else if (read_index == DDRAM_BURSTCNT-1'b1) state <= SEND;
            end
            SEND: begin
                if (owner == VIDEO) begin
                    v_ack <= running && !cancelled;
                    v_rdata <= value;
                    index <= index + 1'd1;
                end else begin
                    m_ack <= running && !cancelled;
                    m_rdata <= value;
                    // The 68030 starts at the critical long and wraps
                    // within a 16-byte cache line, never into the next.
                    index[1:0] <= index[1:0] + 1'd1;
                end
                left <= left - 1'd1;
                if (left == 0) state <= IDLE;
            end
        endcase
    end
endmodule
