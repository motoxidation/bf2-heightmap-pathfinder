; hgt.asm - the height file and the ground under it.
;
;   .hgt, everything little endian:
;     0   "BF2H"
;     4   u32  samples per side (n)
;     8   f64  meters between samples
;     16  f64  meters per height unit
;     24  f64  water level, meters
;     32  n*n  u16 heights, rows south to north, columns west to east
;
; game coordinates: x east, z north, the level centered on 0,0.

HGT_MAGIC   equ 0x48324642          ; "BF2H"
HGT_HEAD    equ 32

section .data
align 8
k_half:     dq 0.5
k_one:      dq 1.0
k_two:      dq 2.0
k_cell:     dq 4.0                  ; routing grid, meters. same as the bot uses
k_slope:    dq 0.9                  ; rise over run a car or tank still climbs
k_wet:      dq 0.8                  ; this close above the water still counts as water
k_clampm:   dq 1.001
k_absmask:  dq 0x7FFFFFFFFFFFFFFF, 0
s_nothgt:   db "not a .hgt file (make one with hgt-dig): ", 0

section .bss
alignb 8
hn:         resq 1                  ; samples per side
hstep:      resq 1
hunit:      resq 1
hwater:     resq 1
hhalf:      resq 1                  ; half the level's width
hdata:      resq 1
gn:         resq 1                  ; routing cells per side
blocked:    resq 1                  ; gn*gn bytes, 1 = no car goes there
edge:       resq 1                  ; gn*gn bytes, 1 = next to water or a cliff
hmax_f:     resq 1                  ; n - 1.001, the clamp for lookups

section .text

; rdi = path
hgt_load:
    push rbx
    mov rbx, rdi
    call map_file
    cmp rdx, HGT_HEAD
    jb .bad
    cmp dword [rax], HGT_MAGIC
    jne .bad
    mov ecx, [rax+4]
    mov [hn], rcx
    imul rcx, rcx
    lea rcx, [rcx*2+HGT_HEAD]
    cmp rdx, rcx
    jb .bad
    cmp qword [hn], 2
    jb .bad
    movsd xmm0, [rax+8]
    movsd [hstep], xmm0
    movsd xmm0, [rax+16]
    movsd [hunit], xmm0
    movsd xmm0, [rax+24]
    movsd [hwater], xmm0
    add rax, HGT_HEAD
    mov [hdata], rax
    pop rbx
    ret
.bad:
    mov rdi, s_nothgt
    mov rsi, rbx
    jmp die2

; after hgt_load (and maybe a new water level): half width, grid size
hgt_setup:
    mov rax, [hn]
    dec rax
    cvtsi2sd xmm0, rax
    mulsd xmm0, [hstep]
    divsd xmm0, [k_two]
    movsd [hhalf], xmm0
    addsd xmm0, xmm0
    divsd xmm0, [k_cell]
    cvttsd2si rax, xmm0
    mov [gn], rax
    mov rax, [hn]
    cvtsi2sd xmm0, rax
    subsd xmm0, [k_clampm]
    movsd [hmax_f], xmm0
    ret

; xmm0 = x, xmm1 = z -> xmm0 = ground height in meters, bilinear between samples
height:
    addsd xmm0, [hhalf]
    divsd xmm0, [hstep]
    addsd xmm1, [hhalf]
    divsd xmm1, [hstep]
    xorpd xmm2, xmm2
    maxsd xmm0, xmm2
    maxsd xmm1, xmm2
    minsd xmm0, [hmax_f]
    minsd xmm1, [hmax_f]
    cvttsd2si rax, xmm0             ; i
    cvttsd2si rdx, xmm1             ; j
    cvtsi2sd xmm2, rax
    subsd xmm0, xmm2                ; tx
    cvtsi2sd xmm2, rdx
    subsd xmm1, xmm2                ; tz
    mov rcx, [hn]
    imul rdx, rcx
    add rdx, rax
    mov rax, [hdata]
    lea rax, [rax+rdx*2]            ; h[j][i]
    movsd xmm6, [k_one]
    subsd xmm6, xmm0                ; 1 - tx
    movzx edx, word [rax]
    cvtsi2sd xmm2, edx
    mulsd xmm2, xmm6
    movzx edx, word [rax+2]
    cvtsi2sd xmm3, edx
    mulsd xmm3, xmm0
    addsd xmm2, xmm3                ; a
    movzx edx, word [rax+rcx*2]
    cvtsi2sd xmm4, edx
    mulsd xmm4, xmm6
    movzx edx, word [rax+rcx*2+2]
    cvtsi2sd xmm3, edx
    mulsd xmm3, xmm0
    addsd xmm4, xmm3                ; b
    movsd xmm6, [k_one]
    subsd xmm6, xmm1
    mulsd xmm2, xmm6
    mulsd xmm4, xmm1
    addsd xmm2, xmm4
    mulsd xmm2, [hunit]
    movapd xmm0, xmm2
    ret

; eax = gx, edx = gz -> xmm0 = x, xmm1 = z of the cell's middle
cell_xz:
    cvtsi2sd xmm0, eax
    mulsd xmm0, [k_cell]
    subsd xmm0, [hhalf]
    addsd xmm0, [k_two]
    cvtsi2sd xmm1, edx
    mulsd xmm1, [k_cell]
    subsd xmm1, [hhalf]
    addsd xmm1, [k_two]
    ret

; xmm0 = x, xmm1 = z -> eax = gx, edx = gz, clamped to the grid
cell_of:
    addsd xmm0, [hhalf]
    divsd xmm0, [k_cell]
    cvttsd2si rax, xmm0
    addsd xmm1, [hhalf]
    divsd xmm1, [k_cell]
    cvttsd2si rdx, xmm1
    mov rcx, [gn]
    dec rcx
    test rax, rax
    jns .a
    xor eax, eax
.a:
    cmp rax, rcx
    jle .b
    mov rax, rcx
.b:
    test rdx, rdx
    jns .c
    xor edx, edx
.c:
    cmp rdx, rcx
    jle .d
    mov rdx, rcx
.d:
    ret

; which cells a car can use: not water, not steeper than k_slope towards any side,
; plus the cells along the edge of that, which cost extra so routes keep off it
grid_build:
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, 32
    mov rdi, [gn]
    imul rdi, rdi
    mov rbx, rdi
    call alloc
    mov [blocked], rax
    mov rdi, rbx
    call alloc
    mov [edge], rax
    xor r13d, r13d                  ; gz
.rz:
    cmp r13, [gn]
    jae .edges
    xor r12d, r12d                  ; gx
.rx:
    cmp r12, [gn]
    jae .rzn
    mov eax, r12d
    mov edx, r13d
    call cell_xz
    movsd [rsp], xmm0
    movsd [rsp+8], xmm1
    call height
    movsd [rsp+16], xmm0            ; h0
    mov r14d, 1
    movsd xmm1, [hwater]
    addsd xmm1, [k_wet]
    comisd xmm0, xmm1
    jbe .mark                       ; water
    xor r15d, r15d                  ; the four neighbours, 4 m away
.nb:
    movsd xmm0, [rsp]
    movsd xmm1, [rsp+8]
    lea rax, [nb_dx]
    addsd xmm0, [rax+r15*8]
    lea rax, [nb_dz]
    addsd xmm1, [rax+r15*8]
    call height
    subsd xmm0, [rsp+16]
    andpd xmm0, [k_absmask]
    divsd xmm0, [k_cell]
    comisd xmm0, [k_slope]
    ja .mark
    inc r15d
    cmp r15d, 4
    jb .nb
    xor r14d, r14d
.mark:
    mov rax, r13
    imul rax, [gn]
    add rax, r12
    add rax, [blocked]
    mov [rax], r14b
    inc r12
    jmp .rx
.rzn:
    inc r13
    jmp .rz

.edges:
    mov rcx, [gn]
    mov r8, [blocked]
    mov r9, [edge]
    mov r13d, 1
.ez:
    lea rax, [rcx-1]
    cmp r13, rax
    jae .done
    mov r12d, 1
.ex:
    lea rax, [rcx-1]
    cmp r12, rax
    jae .ezn
    mov rax, r13
    imul rax, rcx
    add rax, r12
    cmp byte [r8+rax], 0
    jne .exn
    mov dl, [r8+rax-1]
    or dl, [r8+rax+1]
    mov r10, rax
    sub r10, rcx
    or dl, [r8+r10]
    lea r10, [rax+rcx]
    or dl, [r8+r10]
    test dl, dl
    jz .exn
    mov byte [r9+rax], 1
.exn:
    inc r12
    jmp .ex
.ezn:
    inc r13
    jmp .ez
.done:
    add rsp, 32
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

section .data
align 8
nb_dx:      dq 4.0, -4.0, 0.0, 0.0
nb_dz:      dq 0.0, 0.0, 4.0, -4.0
section .text
