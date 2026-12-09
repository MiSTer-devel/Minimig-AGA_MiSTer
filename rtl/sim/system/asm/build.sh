#!/bin/sh
# Assemble rtl/sim/system/asm/<name>.s for the 68000 into build/<name>.rom
# (512 KB, the Kickstart ROM's image at $F80000) and build/<name>.bin.
set -e
cd "$(dirname "$0")"
VASM=${VASM:-/opt/amiga-cc/vbcc/bin/vasmm68k_mot}
VLINK=${VLINK:-$(dirname "$VASM")/vlink}
R=$(cd ../../../.. && pwd)
RTG_DRIVER=$R/extra/rtg_driver
mkdir -p build
for t in "$@"; do
	if [ "$t" = t_rtg_p96 ]; then
		$VASM -quiet -Fhunk -m68020 -no-opt -I. -L build/$t.lst -o build/$t.o $t.s
		$VASM -quiet -I$RTG_DRIVER/include -Fhunk -opt-fconst -nowarn=62 \
			$RTG_DRIVER/MiSTer.card.asm -o build/MiSTer.card.o
		$VLINK -b rawbin1 -Ttext 0xF80000 -nostdlib -o build/$t.bin \
			build/$t.o build/MiSTer.card.o
		# rawbin1 honours the linked absolute address, so pad it to a Kickstart ROM.
	else
		$VASM -quiet -Fbin -m68000 -no-opt -L build/$t.lst -o build/$t.bin $t.s
	fi
	python3 -c "
b = open('build/$t.bin','rb').read()
assert len(b) <= 0x80000, 'image too big'
open('build/$t.rom','wb').write(b + b'\xff' * (0x80000 - len(b)))
"
	echo "build/$t.rom"
done
