// Board-independent RAM-backed core. Connect the syscall handshake to a
// platform-specific peripheral (for example, a UART console).
module oneimage_soc #(
    parameter integer ADDRESS_BITS = 16,
    parameter INIT_FILE = "",
    parameter [15:0] RESET_PC = 16'd2,
    parameter [15:0] RESET_SP = 16'hfffc
) (
    input clk,
    input reset,
    output syscall_valid,
    input syscall_ready,
    output [5:0] syscall_number,
    output [15:0] syscall_arg,
    output halted,
    output fault,
    output retired,
    output [15:0] retired_pc
);
    wire mem_valid, mem_ready, mem_write, mem_byte;
    wire [15:0] mem_address, mem_wdata, mem_rdata;

    oneimage_core core (
        .clk(clk), .reset(reset), .reset_pc(RESET_PC), .reset_sp(RESET_SP),
        .mem_valid(mem_valid), .mem_ready(mem_ready), .mem_write(mem_write),
        .mem_byte(mem_byte), .mem_address(mem_address), .mem_wdata(mem_wdata),
        .mem_rdata(mem_rdata), .syscall_valid(syscall_valid),
        .syscall_ready(syscall_ready), .syscall_number(syscall_number),
        .syscall_arg(syscall_arg), .halted(halted), .fault(fault),
        .retired(retired), .retired_pc(retired_pc)
    );

    oneimage_ram #(.ADDRESS_BITS(ADDRESS_BITS), .INIT_FILE(INIT_FILE)) memory (
        .clk(clk), .reset(reset), .valid(mem_valid), .ready(mem_ready),
        .write_en(mem_write), .one_byte(mem_byte), .address(mem_address),
        .wdata(mem_wdata), .rdata(mem_rdata)
    );
endmodule
