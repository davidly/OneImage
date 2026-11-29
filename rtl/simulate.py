#!/usr/bin/env python3
"""Run a 16-bit .oi image on the OneImage RTL with Icarus Verilog."""

import argparse
import os
from pathlib import Path
import struct
import subprocess
import tempfile

HERE = Path(__file__).resolve().parent
HEADER = struct.Struct('<2sBB9I')
RAM_SIZE = 65536


def boot_image(image, arguments, ram_size=RAM_SIZE):
    """Return preloaded RAM, the entry PC and the post-ResetOI stack pointer."""
    source = image.read_bytes()
    if len(source) < HEADER.size:
        raise ValueError('truncated .oi header')
    signature, version, flags, _, code, initialized, bss, stack, needed, upper, pc, pc_upper = (
        HEADER.unpack_from(source))
    if signature != b'OI' or version != 1 or flags & 3 or upper or pc_upper:
        raise ValueError('expected a 16-bit OneImage executable')
    payload = source[HEADER.size:]
    if len(payload) != code + initialized or not 0 <= pc < code:
        raise ValueError('invalid .oi code or initialized data')
    args = [os.fsencode(image.name), *map(os.fsencode, arguments)]
    strings = [arg + b'\0' for arg in args]
    # Match the word-sized argc, argv and env pointers used by oios2.
    header_size = 2 * (len(args) + 5)
    head_size = (header_size + sum(map(len, strings)) + 1) & ~1
    head = ram_size - head_size
    sp = head - 4
    if sp < code + initialized + bss or max(needed, code + initialized + bss + stack) > head:
        raise ValueError(f'image and arguments do not fit in {ram_size} bytes')
    memory = bytearray(ram_size)
    memory[:len(payload)] = payload
    struct.pack_into('<HHH', memory, head, len(args), head + 6, head + header_size - 2)
    address = head + header_size
    for index, string in enumerate(strings):
        struct.pack_into('<H', memory, head + 6 + 2 * index, address)
        memory[address:address + len(string)] = string
        address += len(string)
    # Saved frame and return address for the initial call are both zero.
    return memory, pc, sp


def write_hex(path, memory):
    path.write_text('\n'.join(f'{value:02x}' for value in memory) + '\n', encoding='ascii')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--cycles', type=int, default=25_000_000)
    parser.add_argument('--ram-bytes', type=int, choices=[1 << n for n in range(8, 17)],
                        default=RAM_SIZE, help='power-of-two physical RAM size')
    parser.add_argument('--write-hex', type=Path, help='write RAM contents and print reset inputs')
    parser.add_argument('--trace', type=Path, help='write one PC per retired instruction')
    parser.add_argument('image', type=Path)
    parser.add_argument('arguments', nargs='*')
    args = parser.parse_args()
    try:
        memory, pc, sp = boot_image(args.image, args.arguments, args.ram_bytes)
        if args.write_hex:
            write_hex(args.write_hex, memory)
            print(f'ADDRESS_BITS={args.ram_bytes.bit_length() - 1} RESET_PC=0x{pc:04x} RESET_SP=0x{sp:04x}')
            return 0
        with tempfile.TemporaryDirectory(prefix='oneimage-rtl-') as directory:
            work = Path(directory)
            hexfile = work / 'ram.hex'
            write_hex(hexfile, memory)
            simulator = work / 'sim.vvp'
            compile_command = [os.environ.get('IVERILOG', 'iverilog')]
            if os.environ.get('IVERILOG_BASE'):
                compile_command += ['-B', os.environ['IVERILOG_BASE']]
            compile_command += ['-g2012', '-s', 'sim_oneimage',
                                '-P', f'sim_oneimage.ADDRESS_BITS={args.ram_bytes.bit_length()-1}',
                                '-o', str(simulator)]
            compile_command += [str(HERE / name) for name in
                                ('oneimage_core.v', 'oneimage_ram.v', 'sim_oneimage.sv')]
            subprocess.run(compile_command, check=True)
            runtime = [os.environ.get('VVP', 'vvp')]
            if os.environ.get('IVERILOG_BASE'):
                runtime += ['-M', os.environ['IVERILOG_BASE']]
            runtime += [str(simulator), f'+image={hexfile}', f'+pc={pc:x}', f'+sp={sp:x}',
                        f'+cycles={args.cycles}']
            if args.trace:
                runtime.append(f'+trace={args.trace.resolve()}')
            return subprocess.run(runtime).returncode
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        parser.exit(1, f'OneImage RTL: {error}\n')


if __name__ == '__main__':
    raise SystemExit(main())
