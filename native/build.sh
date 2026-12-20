#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
python3 make_license_pdf.py
python3 make_bootstrap.py
as --64 bootstrap.s -o bootstrap.o
# Generate import libraries from Windows API export declarations.
# The placeholder DLLs are build tools only; they are never shipped or loaded.
for lib in kernel32 user32; do
    python3 - "$lib" <<'PY'
from pathlib import Path
import sys
lib=sys.argv[1]
names=[l.strip() for l in Path(lib+'.def').read_text().splitlines()[2:] if l.strip()]
Path(lib+'-stubs.s').write_text('.text\n'+''.join('.globl '+n+'\n'+n+':\n\tret\n' for n in names))
PY
    as --64 "$lib-stubs.s" -o "$lib-stubs.o"
    ld -mi386pep --dll -e 0 --out-implib "lib$lib.a" -o "$lib-stub.dll" "$lib-stubs.o" "$lib.def"
done
gcc -c launcher.c -o launcher.o -std=c11 -O2 -Wall -Wextra -Werror -mabi=ms -fshort-wchar -ffreestanding -fno-stack-protector -fno-unwind-tables -fno-asynchronous-unwind-tables -mno-red-zone -fpie -fno-builtin -fno-ident -fno-jump-tables -fno-tree-loop-distribute-patterns
# GNU ld's PE linker accepts the position-independent x64 ELF object directly
# and resolves its references to import thunks and data in the resulting PE.
ld -mi386pep --subsystem windows -e mainCRTStartup --image-base 0x140000000 --nxcompat --dynamicbase -o Setup.exe launcher.o bootstrap.o -L. -luser32 -lkernel32
