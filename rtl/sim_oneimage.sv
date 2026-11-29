`timescale 1ns/1ps
module sim_oneimage #(parameter integer ADDRESS_BITS = 16);
    logic clk = 0;
    always #5 clk = !clk;
    logic reset = 1;
    logic [15:0] initial_pc, initial_sp;
    wire mem_valid, mem_ready, mem_write, mem_byte;
    wire [15:0] mem_address, mem_wdata, mem_rdata;
    wire syscall_valid, halted, fault, retired;
    wire [5:0] syscall_number;
    wire [15:0] syscall_arg, retired_pc;
    logic syscall_ready;
    integer cycles = 0, instructions = 0;
    integer limit, print_count, trace_file = 0;
    logic [15:0] char_address;
    string image_path, trace_path;

    oneimage_core core (
        .clk(clk), .reset(reset), .reset_pc(initial_pc), .reset_sp(initial_sp),
        .mem_valid(mem_valid), .mem_ready(mem_ready), .mem_write(mem_write),
        .mem_byte(mem_byte), .mem_address(mem_address), .mem_wdata(mem_wdata),
        .mem_rdata(mem_rdata), .syscall_valid(syscall_valid),
        .syscall_ready(syscall_ready), .syscall_number(syscall_number),
        .syscall_arg(syscall_arg), .halted(halted), .fault(fault),
        .retired(retired), .retired_pc(retired_pc)
    );

    oneimage_ram #(.ADDRESS_BITS(ADDRESS_BITS)) memory (
        .clk(clk), .reset(reset), .valid(mem_valid), .ready(mem_ready),
        .write_en(mem_write), .one_byte(mem_byte), .address(mem_address),
        .wdata(mem_wdata), .rdata(mem_rdata)
    );

    initial begin
        if (!$value$plusargs("image=%s", image_path) ||
            !$value$plusargs("pc=%h", initial_pc) ||
            !$value$plusargs("sp=%h", initial_sp))
            $fatal(1, "image, pc and sp are required");
        if (!$value$plusargs("cycles=%d", limit))
            limit = 25000000;
        if ($value$plusargs("trace=%s", trace_path)) begin
            trace_file = $fopen(trace_path, "w");
            if (trace_file == 0)
                $fatal(1, "cannot open trace file");
        end
        $readmemh(image_path, memory.bytes);
        repeat (2) @(negedge clk);
        reset = 0;
    end

    // Service requests on alternating cycles to exercise syscall backpressure.
    assign syscall_ready = cycles[0];

    always @(posedge clk) begin
        if (!reset) begin
            cycles <= cycles + 1;
            if (syscall_valid && syscall_ready) begin
                case (syscall_number)
                    0: ;
                    1: begin
                        char_address = syscall_arg;
                        print_count = 0;
                        while (memory.bytes[char_address[ADDRESS_BITS-1:0]] != 0 && print_count < 65536) begin
                            $write("%c", memory.bytes[char_address[ADDRESS_BITS-1:0]]);
                            char_address = char_address + 16'd1;
                            print_count = print_count + 1;
                        end
                        if (print_count == 65536)
                            $fatal(1, "unterminated string syscall");
                    end
                    2: $write("%0d", $signed(syscall_arg));
                    default: $fatal(1, "unsupported syscall %0d", syscall_number);
                endcase
            end
        end
    end

    always @(negedge clk) begin
        if (!reset) begin
            if (retired) begin
                instructions = instructions + 1;
                if (trace_file != 0)
                    $fdisplay(trace_file, "%04x", retired_pc);
            end
            if (fault)
                $fatal(1, "illegal instruction %02x at %04x", core.insn[0], core.instruction_pc);
            if (halted) begin
                $fdisplay(32'h80000002, "RTL: %0d cycles, %0d instructions", cycles, instructions);
                if (trace_file != 0)
                    $fclose(trace_file);
                $finish(0);
            end
            if (cycles >= limit)
                $fatal(1, "cycle limit at PC %04x", core.regs[1]);
        end
    end
endmodule
