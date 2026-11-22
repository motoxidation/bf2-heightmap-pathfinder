all: hgt-dig alger-drive

hgt-dig: src/dig.asm src/sys.asm src/out.asm src/inflate.asm src/zip.asm src/hgt.asm
	nasm -f elf64 -I src/ -o dig.o src/dig.asm
	ld -o hgt-dig dig.o

alger-drive: src/drive.asm src/sys.asm src/out.asm src/hgt.asm src/astar.asm
	nasm -f elf64 -I src/ -o drive.o src/drive.asm
	ld -o alger-drive drive.o

clean:
	rm -f hgt-dig alger-drive *.o

.PHONY: all clean
