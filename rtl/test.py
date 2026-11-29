#!/usr/bin/env python3
"""Compare 16-bit RTL output against the OneImage reference emulator."""

import argparse
from pathlib import Path
import subprocess
import sys
import tempfile

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--tools-dir', type=Path, default=ROOT,
                        help='directory containing oia and oios2')
    parser.add_argument('--ram-bytes', type=int, default=65536,
                        help='physical RAM size used in the RTL simulation')
    args = parser.parse_args()
    tools = args.tools_dir.resolve()
    cases = [(HERE / 'smoke.s', []),
             (ROOT / 'testoi.s', []),
             *((ROOT / 'tests' / (name + '.s'), []) for name in
               ('isa_arithmetic', 'isa_memory', 'isa_relations')),
             *((ROOT / (name + '.s'), []) for name in ('eoi', 'sieveoi', 'tttoi'))]
    with tempfile.TemporaryDirectory(prefix='oneimage-rtl-tests-') as directory:
        work = Path(directory)
        for source, arguments in cases:
            local = work / source.name
            local.write_bytes(source.read_bytes())
            image = local.with_suffix('.oi').name
            native_suffix = '.exe' if sys.platform == 'win32' else ''
            subprocess.run([tools / ('oia' + native_suffix), '-w:2', local.name],
                           cwd=work, check=True)
            expected = subprocess.check_output([tools / ('oios2' + native_suffix), image, *arguments],
                                               cwd=work, timeout=30)
            actual = subprocess.check_output([sys.executable, HERE / 'simulate.py',
                                             '--ram-bytes', str(args.ram_bytes), image, *arguments],
                                             cwd=work, timeout=120)
            if expected.replace(b'\r\n', b'\n') != actual.replace(b'\r\n', b'\n'):
                raise SystemExit(f'{source.name}: reference {expected!r}, RTL {actual!r}')
            print(f'{source.name}: output matches oios2', flush=True)


if __name__ == '__main__':
    main()
