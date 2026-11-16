; out.asm - buffered output. one write() per line costs more than the decoding, so we
; collect it here and flush when the buffer fills or when the caller says so

OUTSZ       equ 65536

section .data
align 8
k_ten_o:    dq 10.0
out_fd:     dd 1

section .bss
alignb 8
olen:       resq 1
obuf:       resb OUTSZ

section .text

out_flush:
    push rsi
    push rdi
    push rdx
    push rcx
    push rax
    push r11
    xor esi, esi                    ; bytes written so far
.w:
    mov rdx, [olen]
    sub rdx, rsi
    jz .done
    push rsi
    lea rsi, [obuf+rsi]
    mov edi, [out_fd]
    mov eax, SYS_WRITE
    syscall
    pop rsi
    cmp rax, -EINTR
    je .w
    test rax, rax
    jle .done                       ; reader went away. nothing useful left to do with it
    add rsi, rax
    jmp .w
.done:
    mov qword [olen], 0
    pop r11
    pop rax
    pop rcx
    pop rdx
    pop rdi
    pop rsi
    ret

; al = byte
put_ch:
    push rdx
    mov rdx, [olen]
    cmp rdx, OUTSZ
    jb .ok
    call out_flush
    xor edx, edx
.ok:
    mov [obuf+rdx], al
    inc rdx
    mov [olen], rdx
    pop rdx
    ret

; rdi = zero terminated string
put_s:
    push rdi
.l:
    mov al, [rdi]
    test al, al
    jz .d
    call put_ch
    inc rdi
    jmp .l
.d:
    pop rdi
    ret

; ecx = how many spaces
put_sp:
    test ecx, ecx
    jle .d
    push rcx
.l:
    mov al, ' '
    call put_ch
    dec ecx
    jnz .l
    pop rcx
.d:
    ret

; rax = unsigned, ecx = width (right aligned, 0 = no padding)
put_u:
    push rcx
    call utoa
    pop rdx
    sub edx, ecx
    mov ecx, edx
    call put_sp
    jmp put_s

; rax = signed, ecx = width
put_i:
    test rax, rax
    jns put_u
    push rcx
    neg rax
    call utoa
    pop rdx
    sub edx, ecx
    dec edx
    mov ecx, edx
    call put_sp
    mov al, '-'
    call put_ch
    jmp put_s

; xmm0 = value, ecx = width. one decimal
put_f1:
    push rbx
    push rcx
    mulsd xmm0, [k_ten_o]
    cvtsd2si rax, xmm0
    xor ebx, ebx                    ; 1 = negative
    test rax, rax
    jns .p
    neg rax
    inc ebx
.p:
    xor edx, edx
    mov ecx, 10
    div rcx
    push rdx                        ; the decimal
    call utoa
    pop rdx
    pop rax                         ; width
    sub eax, ecx
    sub eax, 2
    sub eax, ebx
    push rdx
    push rdi
    mov ecx, eax
    call put_sp
    test ebx, ebx
    jz .n
    mov al, '-'
    call put_ch
.n:
    pop rdi
    call put_s
    mov al, '.'
    call put_ch
    pop rax
    add al, '0'
    call put_ch
    pop rbx
    ret
