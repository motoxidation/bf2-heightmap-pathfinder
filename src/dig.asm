; hgt-dig - digs the terrain heights out of a bf2 level and writes a .hgt for alger-drive.
;
; a level's server.zip has HeightmapPrimary.raw (n x n u16, rows south to north) and
; Terrain.con, which says how far apart the samples are and what one height unit is
; (primaryWorldScale x/y/z). we keep every second sample, 4 m apart on most maps, which is
; plenty for driving and a quarter of the size.
;
; x86-64 linux, no libc. make, then ./hgt-dig --help

bits 64
default abs

%include "sys.asm"
%include "out.asm"
%include "inflate.asm"
%include "zip.asm"
%include "hgt.asm"

section .data
prog:       dq s_prog
s_prog:     db "hgt-dig: ", 0
s_usage:
    db "usage: hgt-dig <server.zip> <out.hgt> [--water meters]", 10
    db 10
    db "  server.zip  the level's, from mods/bf2/Levels/<level>/server.zip", 10
    db "  --water     the sea level, it isn't in the zip. wake is about 82, default 0", 10
    db 10
    db "the heightmap is the only thing it takes. alger only takes the lagoon.", 10, 0
o_help:     db "--help", 0
o_h:        db "-h", 0
o_water:    db "--water", 0
f_raw:      db "HeightmapPrimary.raw", 0
f_con:      db "Terrain.con", 0
k_scale:    db "primaryWorldScale", 0
s_noraw:    db "no HeightmapPrimary.raw in there. is that a level's server.zip?", 0
s_nocon:    db "no Terrain.con in there, so no idea how big the level is", 0
s_noscale:  db "Terrain.con doesn't say primaryWorldScale. odd level", 0
s_badwater: db "--water wants a number, like 82", 0
s_toomany:  db "one zip and one output file, that's all it takes", 0
s_wrote1:   db "hgt-dig: ", 0
s_wrote2:   db " x ", 0
s_wrote3:   db " samples, ", 0
s_wrote4:   db " m apart, ", 0
s_wrote5:   db " m across. wrote ", 0

section .bss
alignb 8
arg_zip:    resq 1
arg_out:    resq 1
d_xz:       resq 1
d_yu:       resq 1
d_raw:      resq 1
d_rawlen:   resq 1
d_n:        resq 1
d_m:        resq 1
head:       resb HGT_HEAD

section .text
global _start
_start:
    mov r12, [rsp]
    lea r13, [rsp+16]
    dec r12
    jz usage
.arg:
    test r12, r12
    jz .args_done
    mov rsi, [r13]
    mov rdi, o_help
    call streq
    je usage
    mov rsi, [r13]
    mov rdi, o_h
    call streq
    je usage
    mov rsi, [r13]
    mov rdi, o_water
    call streq
    jne .file
    cmp r12, 2
    jb .badwater
    mov rsi, [r13+8]
    call parse_f
    jc .badwater
    cmp byte [rsi], 0
    jne .badwater
    movsd [hwater], xmm0
    add r13, 16
    sub r12, 2
    jmp .arg
.badwater:
    mov rdi, s_badwater
    jmp die
.file:
    mov rax, [r13]
    cmp qword [arg_zip], 0
    jne .f2
    mov [arg_zip], rax
    jmp .fn
.f2:
    cmp qword [arg_out], 0
    jne .toomany
    mov [arg_out], rax
.fn:
    add r13, 8
    dec r12
    jmp .arg
.toomany:
    mov rdi, s_toomany
    jmp die

.args_done:
    cmp qword [arg_out], 0
    je usage
    mov rdi, [arg_zip]
    call zip_open

    mov rdi, f_con
    call zip_get
    jnc .con
    mov rdi, s_nocon
    jmp die
.con:
    call find_scale

    mov rdi, f_raw
    call zip_get
    jnc .raw
    mov rdi, s_noraw
    jmp die
.raw:
    mov [d_raw], rax
    mov [d_rawlen], rdx
    ; n = floor(sqrt(bytes / 2))
    shr rdx, 1
    cvtsi2sd xmm0, rdx
    sqrtsd xmm0, xmm0
    cvttsd2si rax, xmm0
    mov [d_n], rax
    inc rax
    shr rax, 1
    mov [d_m], rax                  ; (n + 1) / 2 samples kept per side

    ; header
    mov dword [head], HGT_MAGIC
    mov rax, [d_m]
    mov [head+4], eax
    movsd xmm0, [d_xz]
    addsd xmm0, xmm0                ; every second sample, twice as far apart
    movsd [head+8], xmm0
    movsd [hstep], xmm0
    movsd xmm0, [d_yu]
    movsd [head+16], xmm0
    movsd xmm0, [hwater]
    movsd [head+24], xmm0

    ; every second row, every second column
    mov rdi, [d_m]
    imul rdi, rdi
    shl rdi, 1
    call alloc
    mov rdi, rax
    push rax
    mov r8, [d_raw]
    mov r9, [d_n]
    xor ecx, ecx                    ; row
.row:
    cmp rcx, r9
    jae .packed
    xor edx, edx                    ; column
.col:
    cmp rdx, r9
    jae .rown
    mov rax, rcx
    imul rax, r9
    add rax, rdx
    mov ax, [r8+rax*2]
    mov [rdi], ax
    add rdi, 2
    add rdx, 2
    jmp .col
.rown:
    add rcx, 2
    jmp .row
.packed:
    mov rdi, [arg_out]
    call create_file
    mov ebx, eax
    mov edi, ebx
    mov rsi, head
    mov edx, HGT_HEAD
    call write_all
    pop rsi
    mov rdx, [d_m]
    imul rdx, rdx
    shl rdx, 1
    mov edi, ebx
    call write_all

    mov rdi, s_wrote1
    call put_s
    mov rax, [d_m]
    xor ecx, ecx
    call put_u
    mov rdi, s_wrote2
    call put_s
    mov rax, [d_m]
    xor ecx, ecx
    call put_u
    mov rdi, s_wrote3
    call put_s
    movsd xmm0, [hstep]
    xor ecx, ecx
    call put_f1
    mov rdi, s_wrote4
    call put_s
    mov rax, [d_m]
    dec rax
    cvtsi2sd xmm0, rax
    mulsd xmm0, [hstep]
    xor ecx, ecx
    call put_f1
    mov rdi, s_wrote5
    call put_s
    mov rdi, [arg_out]
    call put_s
    mov al, 10
    call put_ch
    call out_flush
    xor edi, edi
    mov eax, SYS_EXIT
    syscall

usage:
    mov rdi, s_usage
    mov esi, 1
    call fputs
    xor edi, edi
    mov eax, SYS_EXIT
    syscall

; rax = Terrain.con, rdx = its length -> d_xz, d_yu from "primaryWorldScale x/y/z"
find_scale:
    push rbx
    mov rbx, rax
    lea r8, [rax+rdx]               ; end
    mov r9d, 17                     ; length of "primaryWorldScale"
.s:
    lea rax, [rbx+r9]
    cmp rax, r8
    ja .none
    xor ecx, ecx
.c:
    mov al, [rbx+rcx]
    cmp al, [k_scale+rcx]
    jne .n
    inc ecx
    cmp ecx, r9d
    jb .c
    lea rsi, [rbx+r9]
.ws:
    cmp rsi, r8
    jae .none
    cmp byte [rsi], ' '
    je .w
    cmp byte [rsi], 9
    jne .num
.w:
    inc rsi
    jmp .ws
.num:
    call parse_f
    jc .none
    movsd [d_xz], xmm0
    cmp byte [rsi], '/'
    jne .none
    inc rsi
    call parse_f
    jc .none
    movsd [d_yu], xmm0
    pop rbx
    ret
.n:
    inc rbx
    jmp .s
.none:
    mov rdi, s_noscale
    jmp die
