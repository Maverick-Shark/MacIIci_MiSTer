// Bank B is a 32-bit port across two 8 MiB chips. The MDU issues one
// pulse per access, including a four-longword 68030 cache-line fill.
// Each half of a longword uses one controller's native 16-bit operation.
module iici_psram (
    input clk, clk_ram, calibrated, running,
    input req, wr, burst,
    input [21:0] word_addr,
    input [3:0] be,
    input [31:0] wdata,
    output reg ack = 0,
    output reg [31:0] rdata,
    output reg [22:0] addr,
    output reg [3:0] mask,
    output reg [31:0] din,
    output [1:0] rd, we,
    input [1:0] ready,
    input [31:0] q
);
    // Keep command and reply stable across the entire toggle handshake.
    reg request = 0, complete = 0, pending = 0, writing;
    reg [1:0] remaining;
    reg [31:0] reply;
    (* altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION FORCED_IF_ASYNCHRONOUS" *)
    reg [1:0] req_sync = 0, ack_sync = 0;

    always @(posedge clk) begin
        ack_sync <= {ack_sync[0], complete};
        ack <= 0;
        if (!running) pending <= 0;
        else if (req) begin
            pending <= 1;
            writing <= wr;
            addr <= {word_addr,1'b0};
            mask <= wr ? be : 4'hf;
            din <= wdata;
            remaining <= burst && !wr ? 3 : 0;
            request <= !request;
        end else if (pending && ack_sync[1] == request) begin
            rdata <= reply;
            ack <= 1;
            if (remaining == 0) pending <= 0;
            else begin
                addr[2:1] <= addr[2:1] + 1'd1;
                remaining <= remaining - 1'd1;
                request <= !request;
            end
        end
    end

    reg active = 0;
    wire start = calibrated && !active && (&ready) && req_sync[1] != complete;
    assign rd = {2{start && !writing}};
    assign we = {2{start && writing}} & {|mask[3:2], |mask[1:0]};
    always @(posedge clk_ram) begin
        req_sync <= {req_sync[0], request};
        if (!calibrated) active <= 0;
        else if (start) active <= 1;
        else if (active && (&ready)) begin
            reply <= q;
            complete <= req_sync[1];
            active <= 0;
        end
    end
endmodule
