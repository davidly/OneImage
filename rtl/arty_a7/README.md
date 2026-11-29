# OneImage on the Digilent Arty A7-100T

This wrapper targets Arty A7-100T revisions D and E. It uses the board's
100 MHz oscillator, 16 KiB of FPGA block RAM, and the onboard USB serial
bridge. OneImage exit lights LD4, and a CPU fault, unsupported syscall, or
unterminated print string lights LD5. The console implements print string
and signed 16-bit print integer. It sends output at 115200 baud, 8N1,
with flow control disabled.

## Bill of materials

| Qty | Item | Part or specification |
| --- | --- | --- |
| 1 | Digilent Arty A7-100T | 410-319-1, XC7A100T-CSG324-1. [DigiKey lists US$314](https://www.digikey.com/en/products/detail/digilent-inc/410-319-1/9445912) before tax and shipping. |
| 1 | USB data cable | USB Micro-B at the board and USB-A or USB-C at the host. Use a cable you already have if possible. |

The cable supplies power, JTAG programming, and the serial console. The
prototype uses the development board and cable with no external components.

## Build and run

Use AMD Vivado ML Standard 2025.2 with Artix-7 device support, Python 3,
and a serial terminal on the host. From the repository root, build the
assembler with `./mall.sh` if needed, then run these commands.

```sh
./oia -w:2 rtl/smoke.s
vivado -mode batch -source rtl/arty_a7/build.tcl -tclargs rtl/smoke.oi build/arty_a7
```

The script generates block RAM initialization from the executable, sets
the boot PC and stack pointer, and runs synthesis, placement, and routing.
It writes utilization and timing reports and emits `oneimage.bit` after
the routed setup and hold checks pass. To change the program, build a
bitstream with a different 16-bit `.oi` executable.

1. Connect the board by USB and set SW0 off. In Vivado Hardware Manager,
   open the local target and program the FPGA with `build/arty_a7/oneimage.bit`.
2. Open the board's USB serial port at 115200 baud, 8 data bits, no parity,
   one stop bit, and no flow control.
3. Set SW0 on. The smoke image should print `42` without a newline and
   light LD4. LD5 should stay off.

SW0 resets the CPU and UART. To restore the initial RAM contents for a
fresh benchmark, reprogram the bitstream with SW0 off. Programming over
JTAG is temporary and lasts until power is removed or the FPGA is
reconfigured.

## Simulate the board's serial output

From the repository root, with Icarus Verilog available and the smoke image
assembled as above, run the following.

```sh
mkdir -p build/arty_sim
python3 rtl/simulate.py --ram-bytes 16384 --write-hex build/arty_sim/ram.hex rtl/smoke.oi
iverilog -g2012 -s sim_arty_a7 -o build/arty_sim/board.vvp \
  rtl/oneimage_core.v rtl/oneimage_ram.v rtl/arty_a7/*.v rtl/arty_a7/sim_arty_a7.sv
(cd build/arty_sim && vvp board.vvp)
```

The testbench decodes the bits on the board's UART pin. Its PC and SP
defaults match the smoke image. For a different image, use the loader's
values with Icarus's `-Psim_arty_a7.PC=...` and `-Psim_arty_a7.SP=...`.

[Digilent pin assignments](https://github.com/Digilent/digilent-xdc/blob/master/Arty-A7-100-Master.xdc) ·
[Arty board documentation](https://digilent.com/shop/arty-a7-100t-artix-7-fpga-development-board/) ·
[AMD Vivado device support](https://docs.amd.com/r/2025.2-English/ug973-vivado-release-notes-install-license/SupportedDevices)
