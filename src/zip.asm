; zip.asm - finding a file in a zip. bf2 keeps every level in a couple of them, the
; heightmap and Terrain.con sit in server.zip.
;
; the directory at the end of the archive says where everything is. names are matched
; without case and without folders, bf2 isn't fussy about either.

EOCD_SIG    equ 0x06054b50
CDIR_SIG    equ 0x02014b50
LOCAL_SIG   equ 0x04034b50

section .data
s_notzip:   db "that's not a zip file: ", 0
s_method:   db "packed with something other than deflate: ", 0
s_broken:   db "broken deflate data in ", 0

section .bss
alignb 8
zbase:      resq 1
zlen:       resq 1
zname:      resq 1

section .text

; rdi = path of the zip
zip_open:
    push rdi
    call map_file
    pop rdi
    mov [zbase], rax
    mov [zlen], rdx
    mov [zname], rdi
    ret

; rsi = entry name (zero terminated, as stored), ecx = its length, rdi = what we want
; -> ZF set if it's the one
name_match:
    push rbx
    ; keep only what's after the last / or backslash
    xor eax, eax
    xor ebx, ebx
.slash:
    cmp eax, ecx
    jae .cmp
    mov dl, [rsi+rax]
    inc eax
    cmp dl, '/'
    je .cut
    cmp dl, '\'
    jne .slash
.cut:
    mov ebx, eax
    jmp .slash
.cmp:
    add rsi, rbx
    sub ecx, ebx
    xor eax, eax
.c:
    cmp eax, ecx
    je .end
    mov dl, [rsi+rax]
    mov dh, [rdi+rax]
    test dh, dh
    jz .no
    or dl, 0x20
    or dh, 0x20
    cmp dl, dh
    jne .no
    inc eax
    jmp .c
.end:
    cmp byte [rdi+rax], 0
    pop rbx
    ret
.no:
    or eax, 1                       ; clears ZF
    pop rbx
    ret

; rdi = file name to find -> rax = its contents, rdx = length. CF if it isn't in there
zip_get:
    push rbx
    push r12
    push r13
    push r14
    mov r14, rdi
    mov r12, [zbase]
    mov r13, [zlen]
    ; the end of central directory record, somewhere in the last 64k
    cmp r13, 22
    jb .notzip
    lea rbx, [r13-22]
.eocd:
    cmp dword [r12+rbx], EOCD_SIG
    je .found
    test rbx, rbx
    jz .notzip
    dec rbx
    mov rax, r13
    sub rax, rbx
    cmp rax, 22+65535
    ja .notzip
    jmp .eocd
.found:
    movzx r8d, word [r12+rbx+10]    ; entries
    mov r9d, [r12+rbx+16]           ; where the directory starts
.entry:
    test r8d, r8d
    jz .missing
    lea rax, [r9+46]
    cmp rax, r13
    ja .notzip
    cmp dword [r12+r9], CDIR_SIG
    jne .notzip
    movzx ecx, word [r12+r9+28]     ; name length
    lea rsi, [r12+r9+46]
    lea rax, [r9+46+rcx]
    cmp rax, r13
    ja .notzip
    push r8
    push r9
    mov rdi, r14
    call name_match
    pop r9
    pop r8
    je .this
    movzx eax, word [r12+r9+28]
    movzx ecx, word [r12+r9+30]
    add eax, ecx
    movzx ecx, word [r12+r9+32]
    add eax, ecx
    lea r9, [r9+46+rax]
    dec r8d
    jmp .entry

.this:
    movzx ebx, word [r12+r9+10]     ; method
    mov r8d, [r12+r9+20]            ; packed size
    mov r10d, [r12+r9+24]           ; real size
    mov eax, [r12+r9+42]            ; local header
    lea rcx, [rax+30]
    cmp rcx, r13
    ja .notzip
    cmp dword [r12+rax], LOCAL_SIG
    jne .notzip
    movzx ecx, word [r12+rax+26]
    movzx edx, word [r12+rax+28]
    add rax, rcx
    add rax, rdx
    add rax, 30                     ; the data
    lea rcx, [rax+r8]
    cmp rcx, r13
    ja .notzip
    lea rsi, [r12+rax]
    test ebx, ebx
    jz .stored
    cmp ebx, 8
    jne .method
    push rsi
    push r8
    push r10
    lea rdi, [r10+16]
    call alloc
    pop r10
    pop r8
    pop rsi
    push rax
    push r10
    mov rdi, rax
    mov rdx, r8
    mov rcx, r10
    call inflate
    pop rdx
    cmp rax, rdx
    pop rax
    jne .broken
    jmp .ok
.stored:
    mov rax, rsi
    mov edx, r8d
.ok:
    clc
    jmp .d
.missing:
    stc
.d:
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
.notzip:
    mov rdi, s_notzip
    mov rsi, [zname]
    jmp die2
.method:
    mov rdi, s_method
    mov rsi, r14
    jmp die2
.broken:
    mov rdi, s_broken
    mov rsi, r14
    jmp die2
