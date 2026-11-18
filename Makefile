hgt-dig: src/dig.asm src/sys.asm src/out.asm src/inflate.asm src/zip.asm src/hgt.asm
	nasm -f elf64 -I src/ -o dig.o src/dig.asm
	ld -o hgt-dig dig.o

clean:
	rm -f hgt-dig *.o

.PHONY: clean
