`timescale 1ns/1ps
module sim_arty_a7;
    parameter integer TICKS = 868;
    parameter [15:0] PC = 2, SP = 16'h3fe6;
    reg clk = 0;
    reg run_switch = 0;
    wire tx, halted, fault;
    reg [7:0] received;
    integer bit_index;
    always #5 clk = !clk;
    oneimage_arty_a7 #(.RESET_PC(PC), .RESET_SP(SP), .UART_TICKS(TICKS)) board (
        .clk100(clk), .run_switch(run_switch), .uart_tx(tx),
        .led_halted(halted), .led_fault(fault)
    );
    initial begin
        repeat (8) @(negedge clk);
        if (tx !== 1'b1 || halted !== 0 || fault !== 0 || board.syscall_valid !== 0)
            $fatal(1, "Board did not hold reset");
        run_switch = 1;
        repeat (20000000) @(posedge clk);
        $fatal(1, "Simulation timed out");
    end
    always @(negedge tx) begin
        #(5*TICKS);
        if (tx !== 0)
            $fatal(1, "Invalid UART start bit");
        for (bit_index = 0; bit_index < 8; bit_index = bit_index + 1) begin
            #(10*TICKS);
            received[bit_index] = tx;
        end
        #(10*TICKS);
        if (tx !== 1)
            $fatal(1, "Invalid UART stop bit");
        $write("%c", received);
    end
    always @(negedge clk) begin
        if (fault)
            $fatal(1, "Board fault");
        if (halted)
            $finish;
    end
endmodule
