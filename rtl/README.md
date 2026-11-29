# OneImage RTL

This core executes native 16-bit OneImage images using ISA v2. It fetches
variable-length instructions a byte at a time and retires one instruction at
a time. The divider and memory-loop instructions advance over multiple
cycles. The core exposes a memory handshake and a separate syscall
handshake.

## Run a program in simulation

Build the OneImage assembler and 16-bit emulator with `./mall.sh`. Install
Icarus Verilog and run these commands from the repository root.

```sh
./oia -w:2 rtl/smoke.s
python3 rtl/simulate.py rtl/smoke.oi
python3 rtl/test.py --tools-dir .
```

The smoke program prints `42`. The test runner assembles fresh 16-bit images
and compares their console output with `oios2`. The simulator prints cycle and
retired-instruction counts to stderr. Use `--trace path` to write the retired
PCs to a file. Set `IVERILOG` and `VVP` to use tools outside PATH.

`simulate.py` loads the executable's code and initialized data, clears the
rest of RAM, and supplies the initial stack and arguments using the same
layout as `oios2`. The testbench services exit, print-string, and print-integer
syscalls. The hardware core exposes requests for a platform to service.

## Synthesize for an FPGA

For a USB-powered development board, see the [Arty A7-100T wrapper and parts
list](arty_a7/README.md).

Synthesize `oneimage_core.v`, `oneimage_ram.v`, and `oneimage_soc.v` with
`oneimage_soc` as the top. The memory adapter implements unaligned,
little-endian word accesses over synchronous byte RAM. Its physical address
width is configurable. Use 16 KiB for the assembly benchmarks.

```sh
python3 rtl/simulate.py --ram-bytes 16384 --write-hex ram.hex rtl/smoke.oi
```

Set `INIT_FILE` to the generated file and set `ADDRESS_BITS`, `RESET_PC`,
and `RESET_SP` to the values printed by the command. The board wrapper
supplies a clock, reset, and a syscall peripheral such as a UART console.
For a core-only integration, hold `mem_ready` low until the requested byte
or word transfer is complete. The request and write data stay stable until
the accepting clock edge. A reset restarts the core using the supplied PC
and stack pointer. RAM initialization applies when the FPGA is configured.

The RTL is board-independent. It contains no pin constraints, UART, or board
programmer.
