// OneImage console syscalls. Stall the processor until output is serialized.
module oneimage_uart_console #(
    parameter integer UART_TICKS = 868
) (
    input clk, reset, valid,
    output ready,
    input [5:0] number,
    input [15:0] arg,
    output fault,
    output read_byte,
    output reg [15:0] address,
    input read_ready,
    input [7:0] read_data,
    output tx
);
    localparam [3:0] IDLE = 0, READ = 1, SEND = 2, MINUS = 3,
                     DIGIT = 4, DRAIN = 5, DONE = 6, FAULT = 7;
    reg [3:0] state;
    reg [13:0] bytes_read;
    reg [7:0] character;
    reg [15:0] magnitude, place_value;
    reg [2:0] place_index;
    reg [3:0] digit;
    reg leading;
    wire uart_ready;
    wire emit_digit = !leading || digit != 0 || place_index == 0;
    wire digit_done = magnitude < place_value;
    wire send = state == SEND || state == MINUS ||
                (state == DIGIT && digit_done && emit_digit);
    wire [7:0] data = state == SEND ? character :
                      state == MINUS ? 8'h2d : 8'h30 + {4'b0, digit};
    assign ready = state == DONE;
    assign read_byte = state == READ;
    assign fault = state == FAULT;

    oneimage_uart_tx #(.TICKS(UART_TICKS)) uart (
        .clk(clk), .reset(reset), .valid(send), .ready(uart_ready),
        .data(data), .tx(tx)
    );

    always @(posedge clk) begin
        if (reset) begin
            state <= IDLE;
        end else case (state)
            IDLE: if (valid) begin
                case (number)
                    0: state <= DONE;
                    1: begin
                        address <= arg;
                        bytes_read <= 0;
                        state <= READ;
                    end
                    2: begin
                        magnitude <= arg[15] ? -arg : arg;
                        place_value <= 16'd10000;
                        place_index <= 4;
                        digit <= 0;
                        leading <= 1;
                        state <= arg[15] ? MINUS : DIGIT;
                    end
                    default: state <= FAULT;
                endcase
            end
            READ: if (read_ready) begin
                if (read_data == 0)
                    state <= DRAIN;
                else if (&bytes_read)
                    state <= FAULT;
                else begin
                    character <= read_data;
                    address <= address + 1'b1;
                    bytes_read <= bytes_read + 1'b1;
                    state <= SEND;
                end
            end
            SEND: if (uart_ready)
                state <= READ;
            MINUS: if (uart_ready)
                state <= DIGIT;
            DIGIT: begin
                if (!digit_done) begin
                    magnitude <= magnitude - place_value;
                    digit <= digit + 1'b1;
                end else if (!emit_digit || uart_ready) begin
                    if (emit_digit)
                        leading <= 0;
                    digit <= 0;
                    place_index <= place_index - 1'b1;
                    case (place_index)
                        4: place_value <= 16'd1000;
                        3: place_value <= 16'd100;
                        2: place_value <= 16'd10;
                        1: place_value <= 16'd1;
                        default: state <= DRAIN;
                    endcase
                end
            end
            DRAIN: if (uart_ready)
                state <= DONE;
            DONE: state <= IDLE;
            default: state <= FAULT;
        endcase
    end
endmodule

// 8N1, least significant data bit first. Idle and stop are high.
module oneimage_uart_tx #(
    parameter integer TICKS = 868
) (
    input clk, reset, valid,
    output ready,
    input [7:0] data,
    output tx
);
    localparam integer TIMER_BITS = TICKS <= 1 ? 1 : $clog2(TICKS);
    reg [TIMER_BITS-1:0] ticks_left;
    reg [3:0] bits_left;
    reg [9:0] frame;
    assign ready = bits_left == 0;
    assign tx = ready || frame[0];
    always @(posedge clk) begin
        if (reset)
            bits_left <= 0;
        else if (ready) begin
            if (valid) begin
                frame <= {1'b1, data, 1'b0};
                bits_left <= 10;
                ticks_left <= TICKS - 1;
            end
        end else if (ticks_left == 0) begin
            frame <= {1'b1, frame[9:1]};
            bits_left <= bits_left - 1'b1;
            ticks_left <= TICKS - 1;
        end else
            ticks_left <= ticks_left - 1'b1;
    end
endmodule
