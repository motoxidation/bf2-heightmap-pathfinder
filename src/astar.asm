; astar.asm - getting alger from a to b without driving him into the lagoon.
;
; a* over the 4 m grid, 8 directions, no squeezing diagonally between two blocked cells.
; cells next to water or a cliff cost three times as much, so routes keep off the edge but
; still take a narrow strip when that's the only way. the heuristic is 1.3 times the
; straight line distance: a bit greedy, a lot faster, and the routes are fine.
;
; then the zig-zag gets pulled tight: from each point, jump to the furthest later point
; you can see in a straight clear line.

section .data
align 8
k_inf:      dq 1.0e18
k_diag:     dq 1.414
k_greed:    dq 1.3
; dx, dz of the 8 steps, and which ones are diagonal
st_dx:      dd 1, -1, 0, 0, 1, 1, -1, -1
st_dz:      dd 0, 0, 1, -1, 1, -1, 1, -1

section .bss
alignb 8
pa_x:       resq 1
pa_z:       resq 1
pb_x:       resq 1
pb_z:       resq 1
max_nodes:  resq 1
g_best:     resq 1                  ; f64 per cell
g_prev:     resq 1                  ; i32 per cell
heap:       resq 1                  ; 16 bytes per entry: f64 key, u64 cell
heap_n:     resq 1
heap_cap:   resq 1
cells:      resq 1                  ; the route as cells, goal first
ncells:     resq 1
wp:         resq 1                  ; waypoints, x z pairs of f64
wp_n:       resq 1
goal_gx:    resq 1
goal_gz:    resq 1
start_c:    resq 1
goal_c:     resq 1
lc_ax:      resq 1
lc_az:      resq 1
lc_dx:      resq 1
lc_dz:      resq 1
lc_n:       resq 1
sp_ax:      resq 1
sp_az:      resq 1

section .text

; xmm0 = x, xmm1 = z -> eax = 1 if a car can be there
clear:
    call cell_of
    imul rdx, [gn]
    add rdx, rax
    mov rax, [blocked]
    movzx eax, byte [rax+rdx]
    xor eax, 1
    ret

; xmm0, xmm1 = from, xmm2, xmm3 = to -> eax = 1 if the straight line between is drivable.
; checks every 2 m
line_clear:
    movsd [lc_ax], xmm0
    movsd [lc_az], xmm1
    subsd xmm2, xmm0
    subsd xmm3, xmm1
    movsd [lc_dx], xmm2
    movsd [lc_dz], xmm3
    mulsd xmm2, xmm2
    mulsd xmm3, xmm3
    addsd xmm2, xmm3
    sqrtsd xmm2, xmm2
    divsd xmm2, [k_two]
    cvttsd2si rax, xmm2
    cmp rax, 1
    jge .n
    mov eax, 1
.n:
    mov [lc_n], rax
    push rbx
    mov ebx, 1
.l:
    cmp rbx, [lc_n]
    ja .yes
    cvtsi2sd xmm2, rbx
    cvtsi2sd xmm3, qword [lc_n]
    divsd xmm2, xmm3                ; t
    movsd xmm0, [lc_dx]
    mulsd xmm0, xmm2
    addsd xmm0, [lc_ax]
    movsd xmm1, [lc_dz]
    mulsd xmm1, xmm2
    addsd xmm1, [lc_az]
    call clear
    test eax, eax
    jz .no
    inc rbx
    jmp .l
.yes:
    mov eax, 1
.no:
    pop rbx
    ret

; eax = gx, edx = gz -> eax = gx, edx = gz of the nearest drivable cell within 40, CF if none.
; rings outwards, rows bottom up, same order the bot looks in
nearest_ok:
    push rbx
    push r12
    push r13
    push r14
    mov r12d, eax
    mov r13d, edx
    xor ebx, ebx                    ; r
.r:
    cmp ebx, 40
    jae .none
    mov r14d, ebx
    neg r14d                        ; dz
.dz:
    cmp r14d, ebx
    jg .rn
    mov r8d, ebx
    neg r8d                         ; dx
.dx:
    cmp r8d, ebx
    jg .dzn
    mov eax, r8d                    ; max(|dx|, |dz|) == r, the ring only
    cdq
    xor eax, edx
    sub eax, edx
    mov ecx, eax
    mov eax, r14d
    cdq
    xor eax, edx
    sub eax, edx
    cmp eax, ecx
    jge .mx
    mov eax, ecx
.mx:
    cmp eax, ebx
    jne .dxn
    lea eax, [r12+r8]
    lea edx, [r13+r14]
    test eax, eax
    js .dxn
    test edx, edx
    js .dxn
    cmp rax, [gn]
    jae .dxn
    cmp rdx, [gn]
    jae .dxn
    mov rcx, rdx
    imul rcx, [gn]
    add rcx, rax
    mov r9, [blocked]
    cmp byte [r9+rcx], 0
    jne .dxn
    clc
    jmp .d
.dxn:
    inc r8d
    jmp .dx
.dzn:
    inc r14d
    jmp .dz
.rn:
    inc ebx
    jmp .r
.none:
    stc
.d:
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; ---- the heap, smallest (key, cell) on top ----

; rsi, rdi = entries -> CF if rsi comes first
%macro HLESS 2
    movsd xmm7, [%1]
    comisd xmm7, [%2]
    jb %%yes
    ja %%no
    mov r11, [%1+8]
    cmp r11, [%2+8]
    jb %%yes
%%no:
    clc
    jmp %%end
%%yes:
    stc
%%end:
%endmacro

; xmm0 = key, rax = cell
heap_push:
    mov rcx, [heap_n]
    cmp rcx, [heap_cap]
    jae .full
    mov r8, [heap]
    mov rdx, rcx
    shl rdx, 4
    movsd [r8+rdx], xmm0
    mov [r8+rdx+8], rax
    inc qword [heap_n]
.up:                                ; rcx = where the new one is
    test rcx, rcx
    jz .d
    lea r9, [rcx-1]
    shr r9, 1
    mov rdx, rcx
    shl rdx, 4
    mov r10, r9
    shl r10, 4
    lea rsi, [r8+rdx]
    lea rdi, [r8+r10]
    HLESS rsi, rdi
    jnc .d
    movdqu xmm7, [rsi]
    movdqu xmm6, [rdi]
    movdqu [rsi], xmm6
    movdqu [rdi], xmm7
    mov rcx, r9
    jmp .up
.d:
    ret
.full:
    mov rdi, s_heapfull
    jmp die

; -> xmm0 = key, rax = cell of the smallest. heap_n must not be 0
heap_pop:
    mov r8, [heap]
    movsd xmm0, [r8]
    mov rax, [r8+8]
    dec qword [heap_n]
    mov rcx, [heap_n]
    shl rcx, 4
    movdqu xmm7, [r8+rcx]
    movdqu [r8], xmm7
    xor ecx, ecx
.down:                              ; rcx = the one sinking
    lea r9, [rcx*2+1]               ; left child
    cmp r9, [heap_n]
    jae .d
    lea r10, [r9+1]
    cmp r10, [heap_n]
    jae .one
    mov rdx, r10
    shl rdx, 4
    mov r11, r9
    shl r11, 4
    lea rsi, [r8+rdx]
    lea rdi, [r8+r11]
    HLESS rsi, rdi
    jnc .one
    mov r9, r10
.one:
    mov rdx, r9
    shl rdx, 4
    mov r10, rcx
    shl r10, 4
    lea rsi, [r8+rdx]
    lea rdi, [r8+r10]
    HLESS rsi, rdi
    jnc .d
    movdqu xmm7, [rsi]
    movdqu xmm6, [rdi]
    movdqu [rsi], xmm6
    movdqu [rdi], xmm7
    mov rcx, r9
    jmp .down
.d:
    ret

; ---- the search ----

; pa_*, pb_*, max_nodes set -> eax = 1 and wp/wp_n filled, or 0 if there's no way
find_path:
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, 16
    cmp qword [g_best], 0
    jne .mem
    mov rdi, [gn]
    imul rdi, rdi
    shl rdi, 3
    call alloc
    mov [g_best], rax
    mov rdi, [gn]
    imul rdi, rdi
    shl rdi, 2
    call alloc
    mov [g_prev], rax
    mov rdi, [gn]
    imul rdi, rdi
    shl rdi, 2
    call alloc
    mov [cells], rax
    mov rdi, [gn]
    imul rdi, rdi
    shl rdi, 4
    add rdi, 16
    call alloc
    mov [wp], rax
    mov rdi, [max_nodes]
    shl rdi, 3
    add rdi, 16
    mov [heap_cap], rdi
    shl rdi, 4
    call alloc
    mov [heap], rax
.mem:
    mov qword [wp_n], 0
    movsd xmm0, [pa_x]
    movsd xmm1, [pa_z]
    call cell_of
    imul rdx, [gn]
    add rax, rdx
    mov [start_c], rax
    movsd xmm0, [pb_x]
    movsd xmm1, [pb_z]
    call cell_of
    call nearest_ok
    jc .none
    mov [goal_gx], rax
    mov [goal_gz], rdx
    imul rdx, [gn]
    add rax, rdx
    mov [goal_c], rax
    ; in plain sight? then just go
    movsd xmm0, [pa_x]
    movsd xmm1, [pa_z]
    movsd xmm2, [pb_x]
    movsd xmm3, [pb_z]
    call line_clear
    test eax, eax
    jz .search
    movsd xmm0, [pb_x]
    movsd xmm1, [pb_z]
    call clear
    test eax, eax
    jz .search
    mov rax, [wp]
    movsd xmm0, [pb_x]
    movsd [rax], xmm0
    movsd xmm0, [pb_z]
    movsd [rax+8], xmm0
    mov qword [wp_n], 1
    jmp .yes

.search:
    mov rcx, [gn]
    imul rcx, rcx
    mov rdi, [g_best]
    mov rax, [k_inf]
    rep stosq
    mov rcx, [gn]
    imul rcx, rcx
    mov rdi, [g_prev]
    mov eax, -1
    rep stosd
    mov rax, [start_c]
    mov rdx, [g_best]
    mov qword [rdx+rax*8], 0
    mov qword [heap_n], 0
    xorpd xmm0, xmm0
    call heap_push
    xor r15d, r15d                  ; nodes looked at
.pop:
    cmp qword [heap_n], 0
    je .ended
    cmp r15, [max_nodes]
    jae .ended
    call heap_pop
    mov rbx, rax                    ; cur
    cmp rax, [goal_c]
    je .ended
    inc r15
    xor edx, edx
    div qword [gn]
    mov r12, rdx                    ; cx
    mov r13, rax                    ; cz
    mov rax, [g_best]
    movsd xmm0, [rax+rbx*8]
    movsd [rsp], xmm0               ; g
    xor r14d, r14d                  ; step
.step:
    cmp r14d, 8
    jae .pop
    movsxd r8, dword [st_dx+r14*4]
    movsxd r9, dword [st_dz+r14*4]
    lea r10, [r12+r8]               ; nx
    lea r11, [r13+r9]               ; nz
    test r10, r10
    js .sn
    test r11, r11
    js .sn
    cmp r10, [gn]
    jae .sn
    cmp r11, [gn]
    jae .sn
    mov rcx, r11
    imul rcx, [gn]
    add rcx, r10                    ; ni
    mov rsi, [blocked]
    cmp byte [rsi+rcx], 0
    jne .sn
    cmp r14d, 4
    jb .straight
    mov rax, r13                    ; diagonal: both sides have to be open
    imul rax, [gn]
    add rax, r10
    cmp byte [rsi+rax], 0
    jne .sn
    mov rax, r11
    imul rax, [gn]
    add rax, r12
    cmp byte [rsi+rax], 0
    jne .sn
    movsd xmm1, [k_diag]
    jmp .cost
.straight:
    movsd xmm1, [k_one]
.cost:
    mov rsi, [edge]
    movzx eax, byte [rsi+rcx]
    lea eax, [rax*2+1]
    cvtsi2sd xmm2, eax
    mulsd xmm1, xmm2
    movsd xmm0, [rsp]
    addsd xmm0, xmm1                ; ng
    mov rsi, [g_best]
    comisd xmm0, [rsi+rcx*8]
    jae .sn
    movsd [rsi+rcx*8], xmm0
    mov rsi, [g_prev]
    mov [rsi+rcx*4], ebx
    mov rax, r10
    sub rax, [goal_gx]
    imul rax, rax
    mov rdx, r11
    sub rdx, [goal_gz]
    imul rdx, rdx
    add rax, rdx
    cvtsi2sd xmm1, rax
    sqrtsd xmm1, xmm1
    mulsd xmm1, [k_greed]
    addsd xmm0, xmm1
    mov rax, rcx
    call heap_push
.sn:
    inc r14d
    jmp .step

.ended:
    mov rax, [goal_c]
    cmp rax, [start_c]
    je .walk
    mov rsi, [g_prev]
    cmp dword [rsi+rax*4], -1
    je .none
.walk:                              ; goal back to start
    mov rdi, [cells]
    xor ecx, ecx
    mov rax, [goal_c]
.wl:
    mov [rdi+rcx*4], eax
    inc rcx
    cmp rax, [start_c]
    je .wd
    mov rsi, [g_prev]
    movsxd rax, dword [rsi+rax*4]
    jmp .wl
.wd:
    mov [ncells], rcx
    call pull
.yes:
    mov eax, 1
    jmp .d
.none:
    xor eax, eax
.d:
    add rsp, 16
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; k = rcx, counting from the start -> xmm0, xmm1 = middle of route cell k
route_pt:
    mov rax, [ncells]
    sub rax, rcx
    dec rax
    mov rdx, [cells]
    mov eax, [rdx+rax*4]
    xor edx, edx
    div qword [gn]
    xchg eax, edx                   ; eax = gx, edx = gz
    jmp cell_xz

; string pulling, cells -> wp
pull:
    push rbx
    push r12
    movsd xmm0, [pa_x]
    movsd [sp_ax], xmm0
    movsd xmm0, [pa_z]
    movsd [sp_az], xmm0
    xor ebx, ebx                    ; i
.i:
    cmp rbx, [ncells]
    jae .d
    mov r12, [ncells]
    dec r12                         ; j
.j:
    cmp r12, rbx
    jbe .take
    mov rcx, r12
    call route_pt
    movapd xmm2, xmm0
    movapd xmm3, xmm1
    movsd xmm0, [sp_ax]
    movsd xmm1, [sp_az]
    call line_clear
    test eax, eax
    jnz .take
    dec r12
    jmp .j
.take:
    mov rcx, r12
    call route_pt
    movsd [sp_ax], xmm0
    movsd [sp_az], xmm1
    mov rax, [wp_n]
    shl rax, 4
    add rax, [wp]
    movsd [rax], xmm0
    movsd [rax+8], xmm1
    inc qword [wp_n]
    lea rbx, [r12+1]
    jmp .i
.d:
    pop r12
    pop rbx
    ret

section .data
s_heapfull: db "ran out of heap. raise --max-nodes? no, lower it", 0
section .text
