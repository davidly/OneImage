// Arty A7-100T console computer. SW0 holds the CPU in reset when off.
module oneimage_arty_a7 #(
    parameter IMAGE = "ram.hex",
    parameter [15:0] RESET_PC = 16'd2,
    parameter [15:0] RESET_SP = 16'h3fe6,
    parameter integer UART_TICKS = 868
) (
    input clk100,
    input run_switch,
    output uart_tx,
    output led_halted,
    output led_fault
);
    (* ASYNC_REG = "TRUE" *) reg [1:0] run_sync = 0;
    always @(posedge clk100)
        run_sync <= {run_sync[0], run_switch};
    wire reset = !run_sync[1];

    wire cpu_valid, cpu_ready, cpu_write, cpu_byte;
    wire [15:0] cpu_address, cpu_wdata, ram_rdata;
    wire syscall_valid, syscall_ready, cpu_fault, console_fault;
    wire [5:0] syscall_number;
    wire [15:0] syscall_arg;
    wire console_read;
    wire [15:0] console_address;
    wire ram_ready;

    // The CPU is stalled at its syscall for the entire console transaction.
    assign cpu_ready = !syscall_valid && ram_ready;
    assign led_fault = cpu_fault || console_fault;
    oneimage_core cpu (
        .clk(clk100), .reset(reset), .reset_pc(RESET_PC), .reset_sp(RESET_SP),
        .mem_valid(cpu_valid), .mem_ready(cpu_ready), .mem_write(cpu_write),
        .mem_byte(cpu_byte), .mem_address(cpu_address), .mem_wdata(cpu_wdata),
        .mem_rdata(ram_rdata), .syscall_valid(syscall_valid),
        .syscall_ready(syscall_ready), .syscall_number(syscall_number),
        .syscall_arg(syscall_arg), .halted(led_halted), .fault(cpu_fault),
        .retired(), .retired_pc()
    );
    oneimage_ram #(.ADDRESS_BITS(14), .INIT_FILE(IMAGE)) memory (
        .clk(clk100), .reset(reset), .ready(ram_ready),
        .valid(syscall_valid ? console_read : cpu_valid),
        .write_en(!syscall_valid && cpu_write),
        .one_byte(syscall_valid || cpu_byte),
        .address(syscall_valid ? console_address : cpu_address),
        .wdata(cpu_wdata), .rdata(ram_rdata)
    );
    oneimage_uart_console #(.UART_TICKS(UART_TICKS)) console (
        .clk(clk100), .reset(reset), .valid(syscall_valid), .ready(syscall_ready),
        .number(syscall_number), .arg(syscall_arg), .fault(console_fault),
        .read_byte(console_read), .address(console_address),
        .read_ready(ram_ready), .read_data(ram_rdata[7:0]), .tx(uart_tx)
    );
endmodule
