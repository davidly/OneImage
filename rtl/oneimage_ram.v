// Single-port synchronous byte RAM adapter. A word request transfers two
// consecutive bytes on separate cycles, including at odd addresses.
module oneimage_ram #(
    parameter integer ADDRESS_BITS = 16,
    parameter INIT_FILE = ""
) (
    input clk,
    input reset,
    input valid,
    output ready,
    input write_en,
    input one_byte,
    input [15:0] address,
    input [15:0] wdata,
    output reg [15:0] rdata
);
    localparam [1:0] IDLE = 2'd0;
    localparam [1:0] HIGH_BYTE = 2'd1;
    localparam [1:0] RESPOND = 2'd2;
    reg [1:0] state;
    reg [7:0] bytes [0:(1 << ADDRESS_BITS)-1];
    reg [ADDRESS_BITS-1:0] high_address;
    reg high_write;
    reg [7:0] high_data, low_read;
    wire second_byte = state == HIGH_BYTE;
    wire transfer = !reset && ((state == IDLE && valid) || second_byte);
    wire [ADDRESS_BITS-1:0] byte_address = second_byte ? high_address : address[ADDRESS_BITS-1:0];
    wire byte_write = second_byte ? high_write : write_en;
    wire [7:0] byte_wdata = second_byte ? high_data : wdata[7:0];
    reg [7:0] read_register;

    initial begin
        if (INIT_FILE != "")
            $readmemh(INIT_FILE, bytes);
    end

    assign ready = !reset && state == RESPOND;

    // One addressed operation on the RAM per clock. Keeping the read outside
    // the reset block allows FPGA tools to infer synchronous block RAM.
    always @(posedge clk) begin
        if (transfer) begin
            if (byte_write)
                bytes[byte_address] <= byte_wdata;
            else
                read_register <= bytes[byte_address];
        end
    end

    // Capture the synchronous read output on the following clock. A word's
    // low byte is available while the high-byte request is being accepted.
    reg word_access;
    always @(posedge clk) begin
        if (reset) begin
            state <= IDLE;
            word_access <= 0;
            low_read <= 0;
        end else begin
            case (state)
                IDLE: if (valid) begin
                    high_address <= address[ADDRESS_BITS-1:0] + 1'b1;
                    high_write <= write_en;
                    high_data <= wdata[15:8];
                    word_access <= !one_byte;
                    state <= one_byte ? RESPOND : HIGH_BYTE;
                end
                HIGH_BYTE: begin
                    low_read <= read_register;
                    state <= RESPOND;
                end
                RESPOND: if (valid)
                    state <= IDLE;
                default: state <= IDLE;
            endcase
        end
    end
    // The final read byte is stable before the accepting RESPOND edge.
    always @* begin
        if (word_access)
            rdata = {read_register, low_read};
        else
            rdata = {8'b0, read_register};
    end
endmodule
