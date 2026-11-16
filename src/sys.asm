; sys.asm - the bits of linux we talk to, raw syscalls, files, memory, a few string helpers

SYS_READ         equ 0
SYS_WRITE        equ 1
SYS_OPEN         equ 2
SYS_CLOSE        equ 3
SYS_FSTAT        equ 5
SYS_MMAP         equ 9
SYS_EXIT         equ 60

EINTR            equ 4
O_WRONLY_CREAT   equ 0x241          ; O_WRONLY | O_CREAT | O_TRUNC

section .data
s_nl:       db 10, 0
s_noopen:   db "can't open ", 0
s_nomem:    db "out of memory. that's a big island", 0
s_nowrite:  db "can't write ", 0

section .bss
alignb 8
numbuf:     resb 24
statbuf:    resb 144

section .text

; rdi = string -> rax = length
strlen:
    xor eax, eax
.l:
    cmp byte [rdi+rax], 0
    je .d
    inc rax
    jmp .l
.d:
    ret

; rdi = string, esi = fd
fputs:
    push rdi
    push rsi
    call strlen
    mov rdx, rax
    pop rdi
    pop rsi
    mov eax, SYS_WRITE
    syscall
    ret

eputs:
    mov esi, 2
    jmp fputs

; rdi = message. "<prog>: message", exit 1
die:
    push rdi
    mov rdi, [prog]
    call eputs
    pop rdi
    call eputs
    mov rdi, s_nl
    call eputs
    mov edi, 1
    mov eax, SYS_EXIT
    syscall

; rdi = message, rsi = what it is about
die2:
    push rsi
    push rdi
    mov rdi, [prog]
    call eputs
    pop rdi
    call eputs
    pop rdi
    call eputs
    mov rdi, s_nl
    call eputs
    mov edi, 1
    mov eax, SYS_EXIT
    syscall

; rsi, rdi = strings -> ZF set if equal
streq:
    xor ecx, ecx
.l:
    mov al, [rsi+rcx]
    cmp al, [rdi+rcx]
    jne .d
    inc rcx
    test al, al
    jnz .l
.d:
    ret

; rdi = decimal string -> rax, CF set if it isn't one (or doesn't fit 32 bits)
parse_u:
    xor eax, eax
    cmp byte [rdi], 0
    je .bad
.l:
    movzx ecx, byte [rdi]
    test ecx, ecx
    jz .ok
    sub ecx, '0'
    cmp ecx, 9
    ja .bad
    imul rax, rax, 10
    add rax, rcx
    mov edx, 0xFFFFFFFF
    cmp rax, rdx
    ja .bad
    inc rdi
    jmp .l
.ok:
    clc
    ret
.bad:
    stc
    ret

; rax = value -> rdi = its decimal string (in numbuf), rcx = its length
utoa:
    lea rdi, [numbuf+23]
    mov byte [rdi], 0
    mov ecx, 10
.l:
    xor edx, edx
    div rcx
    add dl, '0'
    dec rdi
    mov [rdi], dl
    test rax, rax
    jnz .l
    lea rcx, [numbuf+23]
    sub rcx, rdi
    ret

; rdi = bytes wanted -> rax = fresh zeroed memory
alloc:
    mov rsi, rdi
    xor edi, edi
    mov edx, 3                      ; read, write
    mov r10d, 0x22                  ; private, anonymous
    mov r8, -1
    xor r9d, r9d
    mov eax, SYS_MMAP
    syscall
    cmp rax, -4096
    ja .fail
    ret
.fail:
    mov rdi, s_nomem
    jmp die

; rdi = path -> rax = the whole file, mapped read only, rdx = its size. dies if it can't
map_file:
    push rbx
    push r12
    mov r12, rdi
    xor esi, esi
    xor edx, edx
    mov eax, SYS_OPEN
    syscall
    test eax, eax
    js .fail
    mov ebx, eax
    mov edi, eax
    mov rsi, statbuf
    mov eax, SYS_FSTAT
    syscall
    test eax, eax
    js .fail
    mov rsi, [statbuf+48]           ; st_size
    test rsi, rsi
    jz .empty
    push rsi
    xor edi, edi
    mov edx, 1                      ; read
    mov r10d, 2                     ; private
    mov r8d, ebx
    xor r9d, r9d
    mov eax, SYS_MMAP
    syscall
    pop rdx
    cmp rax, -4096
    ja .fail
    push rax
    push rdx
    mov edi, ebx
    mov eax, SYS_CLOSE
    syscall
    pop rdx
    pop rax
    pop r12
    pop rbx
    ret
.empty:
    xor eax, eax
    xor edx, edx
    pop r12
    pop rbx
    ret
.fail:
    mov rdi, s_noopen
    mov rsi, r12
    jmp die2

; rdi = path -> eax = fd of a fresh file (rw for everyone the umask allows)
create_file:
    push rdi
    mov esi, O_WRONLY_CREAT
    mov edx, 644o
    mov eax, SYS_OPEN
    syscall
    pop rsi
    test eax, eax
    js .fail
    ret
.fail:
    mov rdi, s_nowrite
    jmp die2

; edi = fd, rsi = data, rdx = length. all of it, or die
write_all:
.l:
    test rdx, rdx
    jz .d
    push rdi
    push rsi
    push rdx
    mov eax, SYS_WRITE
    syscall
    pop rdx
    pop rsi
    pop rdi
    cmp rax, -EINTR
    je .l
    test rax, rax
    jle .fail
    add rsi, rax
    sub rdx, rax
    jmp .l
.d:
    ret
.fail:
    mov rdi, s_nowrite
    mov rsi, s_thefile
    jmp die2

section .data
s_thefile:  db "the output file", 0
section .text

; rsi = text -> xmm0 = the number at the start of it, rsi just past it. CF if there's no number.
; digits go into one integer and get divided by a power of ten once, which keeps short
; decimals like 0.15 correctly rounded
parse_f:
    push rbx
    xor ebx, ebx                    ; 1 = negative
    cmp byte [rsi], '-'
    jne .p
    inc ebx
    inc rsi
.p:
    xor eax, eax                    ; mantissa
    xor ecx, ecx                    ; digits seen
    xor edx, edx                    ; digits after the dot
    xor r8d, r8d                    ; seen the dot
.l:
    movzx r9d, byte [rsi]
    cmp r9d, '.'
    jne .dig
    test r8d, r8d
    jnz .end
    inc r8d
    inc rsi
    jmp .l
.dig:
    sub r9d, '0'
    cmp r9d, 9
    ja .end
    inc ecx
    cmp ecx, 18                     ; more digits than a double holds. ignore the rest
    ja .skip
    imul rax, rax, 10
    add rax, r9
    add edx, r8d
.skip:
    inc rsi
    jmp .l
.end:
    test ecx, ecx
    jz .none
    cvtsi2sd xmm0, rax
    divsd xmm0, [pow10+rdx*8]
    test ebx, ebx
    jz .ok
    xorpd xmm1, xmm1
    subsd xmm1, xmm0
    movapd xmm0, xmm1
.ok:
    pop rbx
    clc
    ret
.none:
    pop rbx
    stc
    ret

section .data
align 8
pow10:      dq 1.0, 1e1, 1e2, 1e3, 1e4, 1e5, 1e6, 1e7, 1e8, 1e9
            dq 1e10, 1e11, 1e12, 1e13, 1e14, 1e15, 1e16, 1e17, 1e18
section .text
