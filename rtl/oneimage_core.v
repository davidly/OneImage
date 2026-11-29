// Native 16-bit OneImage ISA v2 core. One outstanding memory transaction.
// A word transaction is little-endian and may be unaligned. The memory
// adapter supplies read data on the clock edge that accepts the request.
module oneimage_core (
    input        clk,
    input        reset,
    input [15:0] reset_pc,
    input [15:0] reset_sp,

    output reg        mem_valid,
    input        mem_ready,
    output reg        mem_write,
    output reg        mem_byte,
    output reg [15:0] mem_address,
    output reg [15:0] mem_wdata,
    input [15:0] mem_rdata,

    output reg        syscall_valid,
    input        syscall_ready,
    output reg [5:0]  syscall_number,
    output reg [15:0] syscall_arg,

    output reg        halted,
    output reg        fault,
    output reg        retired,
    output reg [15:0] retired_pc
);
    localparam [4:0] FETCH = 5'd0;
    localparam [4:0] EXECUTE = 5'd1;
    localparam [4:0] MEMORY = 5'd2;
    localparam [4:0] COMMIT = 5'd3;
    localparam [4:0] STOPPED = 5'd4;
    localparam [4:0] SYSCALL = 5'd5;
    localparam [4:0] LOAD_RESULT = 5'd6;
    localparam [4:0] LOAD_INCREMENT = 5'd7;
    localparam [4:0] PUSH_RESULT = 5'd8;
    localparam [4:0] POP_RESULT = 5'd9;
    localparam [4:0] SWAP_POP = 5'd10;
    localparam [4:0] CALL_PC = 5'd11;
    localparam [4:0] CALL_TARGET = 5'd12;
    localparam [4:0] CALL_INDIRECT = 5'd13;
    localparam [4:0] RETURN_PC = 5'd14;
    localparam [4:0] RETURN_FRAME = 5'd15;
    localparam [4:0] STACK_MATH = 5'd16;
    localparam [4:0] STACK_CMP = 5'd17;
    localparam [4:0] MEMORY_STEP = 5'd18;
    localparam [4:0] MEMORY_BRANCH = 5'd19;
    localparam [4:0] SCAN_STEP = 5'd20;
    localparam [4:0] FILL_STEP = 5'd21;
    localparam [4:0] STRIDE_STEP = 5'd22;
    localparam [4:0] DIVIDE_STEP = 5'd23;
    localparam [4:0] PUSH_SECOND = 5'd24;
    localparam [4:0] POP_SECOND = 5'd25;
    localparam [4:0] STORE_POPPED_ADDRESS = 5'd26;

    reg [4:0] state, continuation;
    reg [15:0] regs [0:7];
    localparam [2:0] Z = 0, PC = 1, SP = 2, FP = 3;
    localparam [2:0] ARG1 = 4, ARG2 = 5, RES = 6, TMP = 7;

    reg [7:0] insn [0:3];
    wire [2:0] dst = insn[0][4:2];
    wire [2:0] src = insn[1][4:2];
    wire [2:0] fn = insn[1][7:5];
    wire is_byte = insn[1][1:0] == 0;
    wire [15:0] imm = {insn[3], insn[2]};
    wire [15:0] absolute = {insn[2], insn[1]};
    wire [15:0] relative = regs[PC] + imm;
    wire [15:0] stride = is_byte ? 16'd1 : 16'd2;

    reg [1:0] fetch_index;
    reg [15:0] instruction_pc;
    wire [15:0] next_pc = regs[PC] + {14'b0, insn[0][1:0]} + 16'd1;
    reg [15:0] address, write_data, read_data;
    reg write_enable, byte_access;

    reg [2:0] result_register, index_register;
    reg sign_byte, table_call, restore_frame;
    reg [15:0] target, index_value, count;
    reg [15:0] stack_discard;
    wire [15:0] next_stride_index = index_value + regs[ARG2];

    reg div_negative, div_both;
    reg [2:0] div_dest;
    reg [15:0] div_numerator, div_denominator, div_quotient;
    reg [16:0] div_remainder;
    reg [4:0] div_left;
    wire [16:0] div_trial = {div_remainder[15:0], div_numerator[15]};
    wire div_bit = div_trial >= {1'b0, div_denominator};
    wire [16:0] div_next_rem = div_bit ? div_trial - {1'b0, div_denominator} : div_trial;
    wire [15:0] div_next_quot = {div_quotient[14:0], div_bit};

    function automatic relation(input [15:0] a, b, input [2:0] kind);
        case (kind)
            0: relation = $signed(a) >  $signed(b);
            1: relation = $signed(a) <  $signed(b);
            2: relation = a == b;
            3: relation = a != b;
            4: relation = $signed(a) >= $signed(b);
            5: relation = $signed(a) <= $signed(b);
            6: relation = !a[0];
            7: relation = a[0];
            default: relation = 1'b0;
        endcase
    endfunction

    function automatic [15:0] frame_address(input [2:0] slot);
        reg signed [15:0] offset;
        begin
            offset = {{13{slot[2]}}, slot};
            frame_address = regs[FP] + ((offset + (slot[2] ? 16'd1 : 16'd3)) << 1);
        end
    endfunction

    function automatic [15:0] scaled(input [15:0] value);
        scaled = is_byte ? value : value << 1;
    endfunction

    task automatic put(input [2:0] regno, input [15:0] value);
        if (regno != Z)
            regs[regno] <= value;
    endtask

    task automatic read_mem(input [15:0] addr, input one_byte, input [4:0] resume);
        begin
            address <= addr;
            byte_access <= one_byte;
            write_enable <= 1'b0;
            continuation <= resume;
            state <= MEMORY;
        end
    endtask

    task automatic write_mem(input [15:0] addr, input one_byte,
                             input [15:0] value, input [4:0] resume);
        begin
            address <= addr;
            byte_access <= one_byte;
            write_enable <= 1'b1;
            write_data <= value;
            continuation <= resume;
            state <= MEMORY;
        end
    endtask

    task automatic load(input [15:0] addr, input one_byte,
                        input [2:0] regno, input signed_byte);
        begin
            result_register <= regno;
            sign_byte <= signed_byte;
            read_mem(addr, one_byte, LOAD_RESULT);
        end
    endtask

    task automatic push_value(input [15:0] value, input [4:0] resume);
        begin
            regs[SP] <= regs[SP] - 16'd2;
            write_mem(regs[SP] - 16'd2, 1'b0, value, resume);
        end
    endtask

    task automatic pop_value(input [4:0] resume);
        begin
            read_mem(regs[SP], 1'b0, resume);
            regs[SP] <= regs[SP] + 16'd2;
        end
    endtask

    task automatic jump(input [15:0] addr);
        begin
            regs[PC] <= addr;
            fetch_index <= 0;
            retired_pc <= instruction_pc;
            retired <= 1'b1;
            state <= FETCH;
        end
    endtask

    task automatic bad_opcode;
        begin
            fault <= 1'b1;
            halted <= 1'b1;
            state <= STOPPED;
        end
    endtask

    task automatic begin_return(input from_frame, input zero_result,
                                input [15:0] discard, input leave_frame);
        reg [15:0] stack;
        begin
            stack = leave_frame ? regs[FP] + 16'd2 : regs[SP];
            restore_frame <= from_frame;
            stack_discard <= discard;
            if (zero_result)
                regs[RES] <= 0;
            read_mem(stack, 1'b0, RETURN_PC);
            regs[SP] <= stack + 16'd2;
        end
    endtask

    task automatic branch(input [15:0] displacement);
        if (displacement <= 3)
            begin_return(!displacement[0], displacement[1], 16'd0, 1'b0);
        else
            jump(regs[PC] + displacement);
    endtask

    task automatic begin_call(input [15:0] base, input frame, input indirect);
        begin
            target <= base;
            table_call <= indirect;
            if (frame)
                push_value(regs[FP], CALL_PC);
            else
                push_value(next_pc, CALL_TARGET);
        end
    endtask

    // Restoring divide, one quotient bit per cycle. moddiv is unsigned.
    task automatic divide(input [15:0] a, b, input [2:0] regno,
                          input signed_divide, input both);
        begin
            if (b == 0) begin
                if (both)
                    push_value(16'd0, COMMIT); // moddiv preserves its dividend
                else begin
                    put(regno, 0);
                    state <= COMMIT;
                end
            end else begin
                div_negative <= a[15] ^ b[15];
                div_both <= both;
                div_dest <= regno;
                div_numerator <= signed_divide && a[15] ? -a : a;
                div_denominator <= signed_divide && b[15] ? -b : b;
                div_remainder <= 0;
                div_quotient <= 0;
                div_left <= 16;
                state <= DIVIDE_STEP;
            end
        end
    endtask

    task automatic math(input [15:0] a, b, input [2:0] kind, regno);
        begin
            if (kind == 3)
                divide(a, b, regno, 1'b1, 1'b0);
            else begin
                case (kind)
                    0: put(regno, a + b);
                    1: put(regno, a - b);
                    2: put(regno, a * b);
                    4: put(regno, a | b);
                    5: put(regno, a ^ b);
                    6: put(regno, a & b);
                    7: put(regno, {15'b0, a != b});
                    default: ;
                endcase
                state <= COMMIT;
            end
        end
    endtask

    always @* begin
        mem_valid = !reset && (state == FETCH || state == MEMORY);
        mem_write = state == MEMORY && write_enable;
        mem_byte = state == FETCH || byte_access;
        mem_address = state == FETCH ? regs[PC] + {14'b0, fetch_index} : address;
        mem_wdata = write_data;
        syscall_valid = !reset && state == SYSCALL;
        syscall_number = {dst, src};
        syscall_arg = regs[ARG1];
    end

    integer i;
    always @(posedge clk) begin
        if (reset) begin
            for (i = 0; i < 8; i = i + 1)
                regs[i] <= 0;
            regs[PC] <= reset_pc;
            regs[SP] <= reset_sp;
            regs[FP] <= reset_sp - 16'd2;
            fetch_index <= 0;
            instruction_pc <= reset_pc;
            retired_pc <= 0;
            retired <= 0;
            halted <= 0;
            fault <= 0;
            state <= FETCH;
        end else begin
            retired <= 0;
            case (state)
                FETCH: if (mem_ready) begin
                    insn[fetch_index] <= mem_rdata[7:0];
                    if (fetch_index == 0)
                        instruction_pc <= regs[PC];
                    if (fetch_index == (fetch_index == 0 ? mem_rdata[1:0] : insn[0][1:0]))
                        state <= EXECUTE;
                    else
                        fetch_index <= fetch_index + 1'b1;
                end
                MEMORY: if (mem_ready) begin
                    read_data <= byte_access ? {8'b0, mem_rdata[7:0]} : mem_rdata;
                    state <= continuation;
                end
                COMMIT: jump(next_pc);
                STOPPED: ;
                SYSCALL: if (syscall_ready) begin
                    if (syscall_number == 0)
                        jump(0);
                    else
                        state <= COMMIT;
                end
                LOAD_RESULT: begin
                    put(result_register, sign_byte ? {{8{read_data[7]}},read_data[7:0]} : read_data);
                    state <= COMMIT;
                end
                LOAD_INCREMENT: begin
                    put(result_register, read_data);
                    put(index_register, (index_register == result_register ?
                        read_data : regs[index_register]) + stride);
                    state <= COMMIT;
                end
                PUSH_RESULT: push_value(read_data, COMMIT);
                PUSH_SECOND: push_value(src == SP ? regs[SP] - 16'd2 : regs[src], COMMIT);
                STORE_POPPED_ADDRESS: write_mem(read_data, 0, regs[result_register], COMMIT);
                POP_RESULT: begin
                    put(result_register, read_data);
                    state <= insn[0][1:0] == 1 ? POP_SECOND : COMMIT;
                end
                POP_SECOND: pop_value(SWAP_POP);
                SWAP_POP: begin
                    put(src, read_data);
                    state <= COMMIT;
                end
                CALL_PC: begin
                    regs[FP] <= regs[SP] - 16'd4;
                    push_value(next_pc, CALL_TARGET);
                end
                CALL_TARGET: begin
                    if (table_call)
                        read_mem(target + (regs[dst] << 1), 1'b0, CALL_INDIRECT);
                    else
                        jump(target + (regs[dst] << 1));
                end
                CALL_INDIRECT: jump(read_data);
                RETURN_PC: if (restore_frame) begin
                    target <= read_data;
                    read_mem(regs[SP], 1'b0, RETURN_FRAME);
                    regs[SP] <= regs[SP] + 16'd2 + stack_discard;
                end else
                    jump(read_data);
                RETURN_FRAME: begin
                    regs[FP] <= read_data;
                    jump(target);
                end
                STACK_MATH: if (insn[0][1:0] == 1)
                    math(read_data, regs[src], fn, dst);
                else begin
                    case (insn[0])
                        8'h20: math(read_data, regs[RES], 3'd2, RES);
                        8'h80: math(read_data, regs[RES], 3'd1, RES);
                        8'ha0: math(read_data, regs[RES], 3'd0, RES);
                        8'ha8: math(read_data, regs[RES], 3'd3, RES);
                        8'he0: math(read_data, regs[RES], 3'd6, RES);
                        default: bad_opcode();
                    endcase
                end
                STACK_CMP: begin
                    put(dst, {15'b0, relation(read_data, regs[src], fn)});
                    state <= COMMIT;
                end
                MEMORY_STEP: write_mem(address, 1'b0, read_data +
                    (insn[0][7:5] == 4 ? 16'd1 : 16'hffff), COMMIT);
                MEMORY_BRANCH: if (relation(regs[dst], read_data, fn))
                    branch({{8{insn[3][7]}}, insn[3]});
                else
                    state <= COMMIT;
                SCAN_STEP: begin
                    if (read_data == 0) begin
                        put(dst, index_value);
                        state <= COMMIT;
                    end else if (index_value + 16'd1 >= count) begin
                        put(dst, index_value + 16'd1);
                        state <= COMMIT;
                    end else begin
                        index_value <= index_value + 16'd1;
                        read_mem(address + stride, is_byte, SCAN_STEP);
                    end
                end
                FILL_STEP: if (count == 1)
                    state <= COMMIT;
                else begin
                    count <= count - 16'd1;
                    write_mem(address + stride, is_byte, regs[TMP], FILL_STEP);
                end
                STRIDE_STEP: begin
                    if (next_stride_index > regs[RES])
                        state <= COMMIT;
                    else begin
                        index_value <= index_value + regs[ARG2];
                        write_mem(regs[ARG1] + scaled(index_value + regs[ARG2]),
                                  is_byte, 16'd0, STRIDE_STEP);
                    end
                end
                DIVIDE_STEP: begin
                    if (div_left == 1) begin
                        if (div_both) begin
                            put(div_dest, div_next_rem[15:0]);
                            push_value(div_next_quot, COMMIT);
                        end else begin
                            put(div_dest, div_negative ? -div_next_quot : div_next_quot);
                            state <= COMMIT;
                        end
                    end else begin
                        div_numerator <= {div_numerator[14:0], 1'b0};
                        div_remainder <= div_next_rem;
                        div_quotient <= div_next_quot;
                        div_left <= div_left - 1'b1;
                    end
                end
                EXECUTE: begin
                    state <= COMMIT;
                    case (insn[0])
                        8'h02, 8'h21, 8'h22, 8'ha4, 8'hc4, 8'he4, 8'he8: bad_opcode();
                        8'h00: begin
                            halted <= 1;
                            retired <= 1;
                            retired_pc <= instruction_pc;
                            state <= STOPPED;
                        end
                        8'h08: begin_return(1, 1, 0, 0);
                        8'h20, 8'h80, 8'ha0, 8'ha8, 8'he0: pop_value(STACK_MATH);
                        8'h28: put(RES, regs[RES] << 1);
                        8'h48: begin_return(0, 1, 0, 0);
                        8'h60: regs[SP] <= regs[SP] + 16'd2;
                        8'h68: begin_return(0, 0, 0, 0);
                        8'h84, 8'hc8: put(RES, 16'd2);
                        8'h88: put(RES, regs[RES] >> 1);
                        8'hc0: begin_return(1, 0, 0, 0);
                        8'hc1: if (insn[1] <= 8)
                            begin_return(1, 0, {7'b0, insn[1], 1'b0}, 1);
                        else
                            bad_opcode();
                        8'h43: if (insn[1][7] || (!insn[1][6] && insn[1][5:3] == Z))
                            bad_opcode();
                        else if (insn[1][6])
                            write_mem(regs[insn[1][2:0]] + imm, 1, regs[insn[1][5:3]], COMMIT);
                        else
                            load(regs[insn[1][2:0]] + imm, 1, insn[1][5:3], 0);
                        8'ha3: begin
                            put(RES, 16'd2);
                            put(TMP, 16'h6c64);
                        end
                        default: case (insn[0][1:0])
                            0: case (insn[0][7:5])
                                0: put(dst, regs[dst] + 16'd1);
                                1: put(dst, regs[dst] - 16'd1);
                                2: push_value(dst == SP ? regs[SP] - 16'd2 : regs[dst], COMMIT);
                                3: begin
                                    result_register <= dst;
                                    pop_value(POP_RESULT);
                                end
                                4: put(dst, 0);
                                5: put(dst, regs[dst] << 1);
                                6: put(dst, regs[dst] >> 1);
                                7: put(dst, {15'b0, regs[dst] == 0});
                                default: bad_opcode();
                            endcase
                            1: case (insn[0][7:5])
                                0: math(regs[dst], regs[src], fn, dst);
                                1: if (relation(regs[dst], regs[src], fn))
                                    put(dst, regs[src]);
                                2: pop_value(STACK_CMP);
                                3: case (fn)
                                    0: load(frame_address(src), 0, dst, 0);
                                    1: write_mem(frame_address(src), 0, regs[dst], COMMIT);
                                    2: begin_return(1, 0, ({13'b0, src} + 16'd1) << 1, 0);
                                    3: put(dst, {{11{insn[1][4]}}, insn[1][4:0]});
                                    4: if (is_byte)
                                        put(dst, {{8{regs[dst][7]}}, regs[dst][7:0]});
                                    5: if (regs[ARG2] != 0) begin
                                        count <= regs[ARG2];
                                        write_mem(regs[ARG1] + scaled(regs[RES]), is_byte, regs[TMP], FILL_STEP);
                                    end
                                    6: begin
                                        index_value <= regs[TMP];
                                        write_mem(regs[ARG1] + scaled(regs[TMP]), is_byte, 16'd0, STRIDE_STEP);
                                    end
                                    7: divide(regs[dst], regs[src], dst, 0, 1);
                                    default: bad_opcode();
                                endcase
                                4: case (fn)
                                    0: state <= SYSCALL;
                                    1: read_mem(frame_address(src), 0, PUSH_RESULT);
                                    2: begin
                                        regs[SP] <= regs[SP] + 16'd2;
                                        // stst reads the value register after popping the address.
                                        result_register <= dst;
                                        read_mem(regs[SP], 0, STORE_POPPED_ADDRESS);
                                    end
                                    3, 6: put(dst, is_byte ? regs[dst] + 16'd2 : regs[dst] - 16'd2);
                                    4: begin
                                        write_mem(regs[dst], is_byte, regs[src], COMMIT);
                                        put(dst, regs[dst] + stride);
                                    end
                                    5: begin
                                        put(dst, regs[src]);
                                        put(src, regs[dst]);
                                    end
                                    default: bad_opcode();
                                endcase
                                5: case (fn)
                                    0: write_mem(regs[dst], is_byte, regs[src], COMMIT);
                                    1: load(regs[src], is_byte, dst, 0);
                                    2: push_value(dst == SP ? regs[SP] - 16'd2 : regs[dst], PUSH_SECOND);
                                    3: begin
                                        result_register <= dst;
                                        pop_value(POP_RESULT);
                                    end
                                    default: bad_opcode();
                                endcase
                                6: put(dst, regs[src]);
                                7: pop_value(STACK_MATH);
                                default: bad_opcode();
                            endcase
                            2: case (insn[0][7:5])
                                0: load(absolute, 0, dst, 0);
                                1: put(dst, absolute);
                                2: write_mem(absolute, 0, regs[dst], COMMIT);
                                3: jump(absolute + (regs[dst] << 1));
                                4, 5: read_mem(absolute + regs[dst], 0, MEMORY_STEP);
                                6: load(absolute + (regs[dst] << 1), 0, RES, 0);
                                7: begin_call(absolute, 1, 0);
                                default: bad_opcode();
                            endcase
                            3: case (insn[0][7:5])
                                0: case (insn[1][1:0])
                                    0: if (relation(regs[dst], regs[src], fn)) branch(imm);
                                    1: if (relation(regs[dst], {13'b0, src} + 16'd1, fn)) branch(imm);
                                    2, 3: read_mem(regs[src] + {8'b0, insn[2]},
                                                   insn[1][1:0] == 2, MEMORY_BRANCH);
                                    default: bad_opcode();
                                endcase
                                1: begin
                                    write_mem(regs[dst], is_byte, imm, COMMIT);
                                    put(dst, regs[dst] + stride);
                                end
                                2: begin
                                    result_register <= dst;
                                    index_register <= src;
                                    read_mem(relative + regs[src], is_byte, LOAD_INCREMENT);
                                end
                                3: begin_call(relative, fn == 0, fn < 2);
                                4: write_mem(relative + scaled(regs[src]), is_byte, regs[dst], COMMIT);
                                5: if (fn == 2)
                                    put(dst, imm);
                                else begin
                                    if (fn == 1) put(src, regs[src] + 16'd1);
                                    load(relative + scaled(regs[src] + (fn == 1 ? 16'd1 : 16'd0)),
                                         is_byte, dst, 0);
                                end
                                6: case (fn)
                                    0: load(relative, is_byte, dst, 0);
                                    1: write_mem(relative, is_byte,
                                                {{10{dst[2]}}, dst, src}, COMMIT);
                                    2: math(regs[src], regs[insn[2][4:2]], insn[2][7:5], dst);
                                    3: put(dst, {15'b0, relation(regs[src], regs[insn[2][4:2]], insn[2][7:5])});
                                    4: if (regs[dst] < imm) begin
                                        index_value <= regs[dst];
                                        count <= imm;
                                        read_mem(regs[src] + scaled(regs[dst]), is_byte, SCAN_STEP);
                                    end
                                    5: write_mem(regs[dst] + scaled(regs[src]), is_byte, imm, COMMIT);
                                    6: write_mem(regs[dst] + scaled(regs[src]), is_byte, regs[insn[2][4:2]], COMMIT);
                                    7: load(regs[src] + scaled(regs[insn[2][4:2]]), is_byte, dst, is_byte);
                                    default: bad_opcode();
                                endcase
                                7: if (relation(regs[dst], regs[src], fn))
                                    write_mem(frame_address(insn[2][4:2]), 0, regs[dst], COMMIT);
                                default: bad_opcode();
                            endcase
                            default: bad_opcode();
                        endcase
                    endcase
                end
                default: bad_opcode();
            endcase
        end
    end
endmodule
