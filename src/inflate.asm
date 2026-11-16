; inflate.asm - deflate decoder, for the zip files the levels live in. no zlib around here.
;
; the slow and simple kind: huffman codes are decoded one bit at a time from a table of
; how many codes there are of each length (canonical codes make that enough). a heightmap
; is a couple of megabytes, it doesn't matter.

section .data
align 2
len_base:   dw 3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31
            dw 35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258
len_extra:  dw 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2
            dw 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0
dist_base:  dw 1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193
            dw 257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145
            dw 8193, 12289, 16385, 24577
dist_extra: dw 0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6
            dw 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13
cl_order:   db 16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15

; a code table: 16 counts, then up to 320 symbols, all u16
H_COUNT     equ 0
H_SYM       equ 32
H_SZ        equ 32+320*2

section .bss
alignb 8
in_ptr:     resq 1
in_end:     resq 1
bitbuf:     resq 1
bitcnt:     resq 1
out_ptr:    resq 1
out_base:   resq 1
out_end:    resq 1
inf_rsp:    resq 1
h_len:      resb H_SZ
h_dist:     resb H_SZ
lens:       resw 320
offs:       resw 16

section .text

; rsi = deflate data, rdx = its length, rdi = output, rcx = output room
; -> rax = bytes written, or -1 if the data is broken
inflate:
    push rbx
    push r12
    push r13
    push r14
    mov [inf_rsp], rsp
    mov [in_ptr], rsi
    add rdx, rsi
    mov [in_end], rdx
    mov [out_ptr], rdi
    mov [out_base], rdi
    add rcx, rdi
    mov [out_end], rcx
    mov qword [bitbuf], 0
    mov qword [bitcnt], 0
.block:
    mov ecx, 1
    call getbits
    mov r14d, eax                   ; last block?
    mov ecx, 2
    call getbits
    cmp eax, 0
    je .stored
    cmp eax, 1
    je .fixed
    cmp eax, 2
    je .dynamic
    jmp inf_fail
.next:
    test r14d, r14d
    jz .block
    mov rax, [out_ptr]
    sub rax, [out_base]
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

.stored:
    mov qword [bitbuf], 0           ; skip to the byte boundary
    mov qword [bitcnt], 0
    mov rsi, [in_ptr]
    lea rax, [rsi+4]
    cmp rax, [in_end]
    ja inf_fail
    movzx ecx, word [rsi]
    movzx eax, word [rsi+2]
    not ax
    cmp eax, ecx
    jne inf_fail
    add rsi, 4
    lea rax, [rsi+rcx]
    cmp rax, [in_end]
    ja inf_fail
    mov rdi, [out_ptr]
    lea rax, [rdi+rcx]
    cmp rax, [out_end]
    ja inf_fail
    rep movsb
    mov [in_ptr], rsi
    mov [out_ptr], rdi
    jmp .next

.fixed:
    xor ecx, ecx
.f1:
    mov eax, 8
    cmp ecx, 144
    jb .f2
    mov eax, 9
    cmp ecx, 256
    jb .f2
    mov eax, 7
    cmp ecx, 280
    jb .f2
    mov eax, 8
.f2:
    mov [lens+rcx*2], ax
    inc ecx
    cmp ecx, 288
    jb .f1
    mov rdi, h_len
    mov rsi, lens
    mov ecx, 288
    call construct
    xor ecx, ecx
.f3:
    mov word [lens+rcx*2], 5
    inc ecx
    cmp ecx, 30
    jb .f3
    mov rdi, h_dist
    mov rsi, lens
    mov ecx, 30
    call construct
    call codes
    jmp .next

.dynamic:
    mov ecx, 5
    call getbits
    lea r12d, [rax+257]             ; literal/length codes
    mov ecx, 5
    call getbits
    lea r13d, [rax+1]               ; distance codes
    mov ecx, 4
    call getbits
    lea ebx, [rax+4]                ; code length codes
    cmp r12d, 286
    ja inf_fail
    cmp r13d, 30
    ja inf_fail
    xor ecx, ecx
.d0:
    mov word [lens+rcx*2], 0
    inc ecx
    cmp ecx, 19
    jb .d0
    xor edx, edx
.d1:
    cmp edx, ebx
    jae .d2
    push rdx
    mov ecx, 3
    call getbits
    pop rdx
    movzx ecx, byte [cl_order+rdx]
    mov [lens+rcx*2], ax
    inc edx
    jmp .d1
.d2:
    mov rdi, h_len
    mov rsi, lens
    mov ecx, 19
    call construct
    lea ebx, [r12+r13]              ; lengths to read
    xor edx, edx                    ; how many so far
.d3:
    cmp edx, ebx
    jae .d9
    push rdx
    mov rdi, h_len
    call decode
    pop rdx
    cmp eax, 16
    jae .rep
    mov [lens+rdx*2], ax
    inc edx
    jmp .d3
.rep:
    push rdx
    cmp eax, 16
    jne .z17
    test edx, edx
    jz inf_fail
    movzx r8d, word [lens+rdx*2-2]
    push r8
    mov ecx, 2
    call getbits
    pop r8
    add eax, 3
    jmp .fill
.z17:
    cmp eax, 17
    jne .z18
    mov ecx, 3
    call getbits
    add eax, 3
    xor r8d, r8d                    ; bits() used it
    jmp .fill
.z18:
    mov ecx, 7
    call getbits
    add eax, 11
    xor r8d, r8d
.fill:
    pop rdx
    lea ecx, [rdx+rax]
    cmp ecx, ebx
    ja inf_fail
.fl:
    mov [lens+rdx*2], r8w
    inc edx
    dec eax
    jnz .fl
    jmp .d3
.d9:
    cmp word [lens+256*2], 0        ; no end of block code, can't be right
    je inf_fail
    mov rdi, h_len
    mov rsi, lens
    mov ecx, r12d
    call construct
    mov rdi, h_dist
    lea rsi, [lens+r12*2]
    mov ecx, r13d
    call construct
    call codes
    jmp inflate.next

inf_fail:
    mov rsp, [inf_rsp]
    mov rax, -1
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; ecx = how many bits, up to 16 -> eax
getbits:
    mov rax, [bitbuf]
    mov rdx, [bitcnt]
.fill:
    cmp rdx, rcx
    jae .take
    mov r8, [in_ptr]
    cmp r8, [in_end]
    jae inf_fail                    ; ran out of input
    movzx r9d, byte [r8]
    inc qword [in_ptr]
    push rcx
    mov ecx, edx
    shl r9, cl
    pop rcx
    or rax, r9
    add rdx, 8
    jmp .fill
.take:
    mov r8, rax
    shr r8, cl
    mov [bitbuf], r8
    sub rdx, rcx
    mov [bitcnt], rdx
    mov r8d, 1
    shl r8d, cl
    dec r8d
    and eax, r8d
    ret

; rdi = table, rsi = u16 code lengths, ecx = how many symbols
construct:
    push rbx
    xor eax, eax
.c0:
    mov word [rdi+H_COUNT+rax*2], 0
    inc eax
    cmp eax, 16
    jb .c0
    xor eax, eax
.c1:
    cmp eax, ecx
    jae .c2
    movzx edx, word [rsi+rax*2]
    inc word [rdi+H_COUNT+rdx*2]
    inc eax
    jmp .c1
.c2:
    mov word [offs+2], 0            ; where each length's symbols start
    mov eax, 1
.c3:
    movzx edx, word [offs+rax*2]
    add dx, [rdi+H_COUNT+rax*2]
    mov [offs+rax*2+2], dx
    inc eax
    cmp eax, 15
    jb .c3
    xor eax, eax
.c4:
    cmp eax, ecx
    jae .c5
    movzx edx, word [rsi+rax*2]
    test edx, edx
    jz .c4n
    movzx ebx, word [offs+rdx*2]
    mov [rdi+H_SYM+rbx*2], ax
    inc word [offs+rdx*2]
.c4n:
    inc eax
    jmp .c4
.c5:
    pop rbx
    ret

; rdi = table -> eax = the next symbol
decode:
    push rbx
    push r12
    push r13
    xor r12d, r12d                  ; code
    xor r13d, r13d                  ; first code of this length
    xor ebx, ebx                    ; index of the first symbol of this length
    mov r10d, 1
.l:
    push rdi
    push r10
    mov ecx, 1
    call getbits
    pop r10
    pop rdi
    or r12d, eax
    movzx eax, word [rdi+H_COUNT+r10*2]
    mov edx, r12d
    sub edx, eax
    cmp edx, r13d
    jl .hit
    add ebx, eax
    add r13d, eax
    shl r13d, 1
    shl r12d, 1
    inc r10d
    cmp r10d, 15
    jbe .l
    jmp inf_fail
.hit:
    mov eax, r12d
    sub eax, r13d
    add eax, ebx
    movzx eax, word [rdi+H_SYM+rax*2]
    pop r13
    pop r12
    pop rbx
    ret

; the literal/length + distance loop of one block
codes:
    push rbx
.l:
    mov rdi, h_len
    call decode
    cmp eax, 256
    jb .lit
    je .done
    sub eax, 257
    cmp eax, 29
    jae inf_fail
    mov ebx, eax
    movzx ecx, word [len_extra+rbx*2]
    call getbits
    movzx ecx, word [len_base+rbx*2]
    add eax, ecx
    mov ebx, eax                    ; length
    mov rdi, h_dist
    call decode
    cmp eax, 30
    jae inf_fail
    push rax
    movzx ecx, word [dist_extra+rax*2]
    call getbits
    pop rcx
    movzx ecx, word [dist_base+rcx*2]
    add eax, ecx                    ; distance
    mov rdi, [out_ptr]
    mov rsi, rdi
    sub rsi, rax
    cmp rsi, [out_base]
    jb inf_fail                     ; points before the start
    lea rax, [rdi+rbx]
    cmp rax, [out_end]
    ja inf_fail
    mov ecx, ebx
    rep movsb                       ; byte by byte on purpose, copies can overlap
    mov [out_ptr], rdi
    jmp .l
.lit:
    mov rdi, [out_ptr]
    cmp rdi, [out_end]
    jae inf_fail
    mov [rdi], al
    inc qword [out_ptr]
    jmp .l
.done:
    pop rbx
    ret
