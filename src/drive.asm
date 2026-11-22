; alger-drive - finds alger a way across the map that doesn't end in the water.
;
; loads a .hgt (hgt-dig makes them), works out where a car or tank can go, and finds a
; route between two points. prints the waypoints, and if you ask, a map of it in the
; terminal or as a .ppm picture.
;
; x86-64 linux, no libc. make, then ./alger-drive --help

bits 64
default abs

%include "sys.asm"
%include "out.asm"
%include "hgt.asm"
%include "astar.asm"

MAP_COLS    equ 100

section .data
prog:       dq s_prog
s_prog:     db "alger-drive: ", 0
s_usage:
    db "usage: alger-drive <map.hgt> [--from x,z --to x,z] [--map] [--ppm file]", 10
    db "                   [--water meters] [--max-nodes n]", 10
    db 10
    db "  --from, --to  game meters, x east and z north, 0,0 is the middle of the map", 10
    db "  --map         draw it in the terminal (the default when there's no route to find)", 10
    db "  --ppm         draw it into a picture instead, one pixel per 4 m", 10
    db "  --water       sea level, if the .hgt has it wrong", 10
    db "  --max-nodes   give up after looking at this many cells. default: all of them", 10
    db 10
    db "alger has driven into the lagoon so you don't have to.", 10, 0
o_help:     db "--help", 0
o_h:        db "-h", 0
o_from:     db "--from", 0
o_to:       db "--to", 0
o_map:      db "--map", 0
o_ppm:      db "--ppm", 0
o_water:    db "--water", 0
o_nodes:    db "--max-nodes", 0
s_unknown:  db "never heard of ", 0
s_needs:    db "that one needs a value: ", 0
s_badxz:    db "wants two numbers with a comma, like 120,-340: ", 0
s_badnum:   db "that's not a number: ", 0
s_half:     db "--from and --to come as a pair", 0
s_nohgt:    db "which map? give it a .hgt file", 0
s_info1:    db ": ", 0
s_info2:    db " x ", 0
s_info3:    db " samples, ", 0
s_info4:    db " m apart, ", 0
s_info5:    db " m across, water at ", 0
s_info6:    db " m. ", 0
s_info7:    db "% of it drivable", 10, 0
s_noway:    db "no way to get there by land. alger would swim, you shouldn't.", 10, 0
s_route1:   db 10, "route for alger, ", 0
s_route2:   db " waypoints, ", 0
s_route3:   db " m", 10, 0
s_start:    db "  start", 10, 0
s_goal:     db "  there", 10, 0
s_moved:    db "  there (nearest spot a car can get to)", 10, 0
s_legend:   db "a = alger   x = where he's going   * = the route   ~ = water   ^ = too steep", 10, 0
s_ppmhead:  db "P6", 10, 0
s_wrote:    db "alger-drive: wrote ", 0

section .bss
alignb 8
arg_hgt:    resq 1
arg_ppm:    resq 1
have_from:  resd 1
have_to:    resd 1
want_map:   resd 1
have_water: resd 1
new_water:  resq 1
found:      resd 1
goal_moved: resd 1
m_cols:     resq 1
m_rows:     resq 1
m_s:        resq 1                  ; cells per character, across
mapbuf:     resq 1
seg_ax:     resq 1
seg_az:     resq 1
hmax:       resq 1
ppm_px:     resq 1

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
    mov rdi, o_map
    call streq
    jne .valued
    mov dword [want_map], 1
    add r13, 8
    dec r12
    jmp .arg
.valued:
    mov rsi, [r13]
    cmp byte [rsi], '-'
    jne .file
    cmp byte [rsi+1], '-'
    jne .file                       ; a negative number, or a file called -something
    cmp r12, 2
    jb .needs
    mov rbx, [r13+8]
    mov rdi, o_from
    call streq
    jne .a1
    mov rsi, rbx
    call parse_xz
    movsd [pa_x], xmm0
    movsd [pa_z], xmm1
    mov dword [have_from], 1
    jmp .shift
.a1:
    mov rsi, [r13]
    mov rdi, o_to
    call streq
    jne .a2
    mov rsi, rbx
    call parse_xz
    movsd [pb_x], xmm0
    movsd [pb_z], xmm1
    mov dword [have_to], 1
    jmp .shift
.a2:
    mov rsi, [r13]
    mov rdi, o_ppm
    call streq
    jne .a3
    mov [arg_ppm], rbx
    jmp .shift
.a3:
    mov rsi, [r13]
    mov rdi, o_water
    call streq
    jne .a4
    mov rsi, rbx
    call parse_f
    jc .badnum
    cmp byte [rsi], 0
    jne .badnum
    movsd [new_water], xmm0
    mov dword [have_water], 1
    jmp .shift
.a4:
    mov rsi, [r13]
    mov rdi, o_nodes
    call streq
    jne .unknown
    mov rdi, rbx
    call parse_u
    jc .badnum
    test rax, rax
    jz .badnum
    mov [max_nodes], rax
.shift:
    add r13, 16
    sub r12, 2
    jmp .arg
.file:
    mov rax, [r13]
    mov [arg_hgt], rax
    add r13, 8
    dec r12
    jmp .arg
.unknown:
    mov rdi, s_unknown
    mov rsi, [r13]
    jmp die2
.needs:
    mov rdi, s_needs
    mov rsi, [r13]
    jmp die2
.badnum:
    mov rdi, s_badnum
    mov rsi, rbx
    jmp die2

.args_done:
    cmp qword [arg_hgt], 0
    jne .h1
    mov rdi, s_nohgt
    jmp die
.h1:
    mov eax, [have_from]
    cmp eax, [have_to]
    je .h2
    mov rdi, s_half
    jmp die
.h2:
    mov rdi, [arg_hgt]
    call hgt_load
    cmp dword [have_water], 0
    je .h3
    movsd xmm0, [new_water]
    movsd [hwater], xmm0
.h3:
    call hgt_setup
    call grid_build
    call info

    cmp dword [have_from], 0
    jne .route
    cmp qword [arg_ppm], 0
    jne .pics
    mov dword [want_map], 1         ; nothing to find, so show the place
    jmp .pics
.route:
    cmp qword [max_nodes], 0
    jne .r1
    mov rax, [gn]
    imul rax, rax
    mov [max_nodes], rax
.r1:
    call find_path
    mov [found], eax
    test eax, eax
    jnz .r2
    mov rdi, s_noway
    call put_s
    jmp .pics
.r2:
    call print_route
.pics:
    cmp dword [want_map], 0
    je .p1
    call draw_map
.p1:
    cmp qword [arg_ppm], 0
    je .bye
    call draw_ppm
.bye:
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

; rsi = "x,z" -> xmm0, xmm1. dies if it isn't
parse_xz:
    push rsi
    call parse_f
    jc .bad
    cmp byte [rsi], ','
    jne .bad
    inc rsi
    movsd [seg_ax], xmm0
    call parse_f
    jc .bad
    cmp byte [rsi], 0
    jne .bad
    movapd xmm1, xmm0
    movsd xmm0, [seg_ax]
    pop rsi
    ret
.bad:
    pop rsi
    mov rdi, s_badxz
    jmp die2

; one line about the map
info:
    mov rdi, [arg_hgt]
    call put_s
    mov rdi, s_info1
    call put_s
    mov rax, [hn]
    xor ecx, ecx
    call put_u
    mov rdi, s_info2
    call put_s
    mov rax, [hn]
    xor ecx, ecx
    call put_u
    mov rdi, s_info3
    call put_s
    movsd xmm0, [hstep]
    xor ecx, ecx
    call put_f1
    mov rdi, s_info4
    call put_s
    movsd xmm0, [hhalf]
    addsd xmm0, xmm0
    xor ecx, ecx
    call put_f1
    mov rdi, s_info5
    call put_s
    movsd xmm0, [hwater]
    xor ecx, ecx
    call put_f1
    mov rdi, s_info6
    call put_s
    mov rcx, [gn]
    imul rcx, rcx
    mov rsi, [blocked]
    xor eax, eax
    xor edx, edx
.c:
    cmp rdx, rcx
    jae .p
    cmp byte [rsi+rdx], 0
    jne .cn
    inc rax
.cn:
    inc rdx
    jmp .c
.p:
    imul rax, rax, 100
    xor edx, edx
    div rcx
    xor ecx, ecx
    call put_u
    mov rdi, s_info7
    jmp put_s

print_route:
    push rbx
    ; length: start, then every waypoint
    xorpd xmm5, xmm5
    movsd xmm2, [pa_x]
    movsd xmm3, [pa_z]
    xor ebx, ebx
.len:
    cmp rbx, [wp_n]
    jae .head
    mov rax, rbx
    shl rax, 4
    add rax, [wp]
    movsd xmm0, [rax]
    movsd xmm1, [rax+8]
    movapd xmm6, xmm0
    movapd xmm7, xmm1
    subsd xmm0, xmm2
    subsd xmm1, xmm3
    mulsd xmm0, xmm0
    mulsd xmm1, xmm1
    addsd xmm0, xmm1
    sqrtsd xmm0, xmm0
    addsd xmm5, xmm0
    movapd xmm2, xmm6
    movapd xmm3, xmm7
    inc rbx
    jmp .len
.head:
    sub rsp, 8
    movsd [rsp], xmm5
    mov rdi, s_route1
    call put_s
    mov rax, [wp_n]
    xor ecx, ecx
    call put_u
    mov rdi, s_route2
    call put_s
    movsd xmm0, [rsp]
    xor ecx, ecx
    call put_f1
    mov rdi, s_route3
    call put_s
    add rsp, 8
    movsd xmm0, [pa_x]
    movsd xmm1, [pa_z]
    mov rdi, s_start
    call .pt
    ; did the goal have to move?
    movsd xmm0, [pb_x]
    movsd xmm1, [pb_z]
    call cell_of
    cmp rax, [goal_gx]
    jne .mv
    cmp rdx, [goal_gz]
    je .nm
.mv:
    mov dword [goal_moved], 1
.nm:
    xor ebx, ebx
.w:
    cmp rbx, [wp_n]
    jae .d
    mov rax, rbx
    shl rax, 4
    add rax, [wp]
    movsd xmm0, [rax]
    movsd xmm1, [rax+8]
    mov rdi, s_nl
    lea rax, [rbx+1]
    cmp rax, [wp_n]
    jne .w1
    mov rdi, s_goal
    cmp dword [goal_moved], 0
    je .w1
    mov rdi, s_moved
.w1:
    call .pt
    inc rbx
    jmp .w
.d:
    pop rbx
    ret
; xmm0, xmm1 = point, rdi = what to put after it
.pt:
    push rdi
    sub rsp, 8
    movsd [rsp], xmm1
    mov ecx, 9
    call put_f1
    movsd xmm0, [rsp]
    mov ecx, 9
    call put_f1
    add rsp, 8
    pop rdi
    jmp put_s

; ---- the terminal map ----

; xmm0, xmm1 = x, z -> rax = index in mapbuf, or -1 if it's off the map
map_index:
    call cell_of
    mov rcx, [gn]
    dec rcx
    sub rcx, rdx                    ; rows go north to south
    mov r8, rax
    xor edx, edx
    mov rax, rcx
    mov rcx, [m_s]
    add rcx, rcx
    div rcx
    cmp rax, [m_rows]
    jae .off
    mov r9, rax
    mov rax, r8
    xor edx, edx
    div qword [m_s]
    cmp rax, [m_cols]
    jae .off
    imul r9, [m_cols]
    add rax, r9
    ret
.off:
    mov rax, -1
    ret

; al = character -> drawn on every spot of the map the route crosses
mark_route:
    push rbx
    push r12
    push r13
    mov r13d, eax
    movsd xmm0, [pa_x]
    movsd [seg_ax], xmm0
    movsd xmm0, [pa_z]
    movsd [seg_az], xmm0
    xor ebx, ebx
.seg:
    cmp rbx, [wp_n]
    jae .d
    mov rax, rbx
    shl rax, 4
    add rax, [wp]
    movsd xmm2, [rax]
    movsd xmm3, [rax+8]
    movsd xmm0, [seg_ax]
    movsd xmm1, [seg_az]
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
    cvttsd2si rax, xmm2             ; one look per meter
    inc rax
    mov [lc_n], rax
    xor r12d, r12d
.p:
    cmp r12, [lc_n]
    ja .pn
    cvtsi2sd xmm2, r12
    cvtsi2sd xmm3, qword [lc_n]
    divsd xmm2, xmm3
    movsd xmm0, [lc_dx]
    mulsd xmm0, xmm2
    addsd xmm0, [lc_ax]
    movsd xmm1, [lc_dz]
    mulsd xmm1, xmm2
    addsd xmm1, [lc_az]
    call map_index
    test rax, rax
    js .px
    add rax, [mapbuf]
    mov [rax], r13b
.px:
    inc r12
    jmp .p
.pn:
    mov rax, rbx
    shl rax, 4
    add rax, [wp]
    movsd xmm0, [rax]
    movsd [seg_ax], xmm0
    movsd xmm0, [rax+8]
    movsd [seg_az], xmm0
    inc rbx
    jmp .seg
.d:
    pop r13
    pop r12
    pop rbx
    ret

draw_map:
    push rbx
    push r12
    push r13
    ; cells per character: wide enough to fit, and twice that downwards, chars are tall
    mov rax, [gn]
    add rax, MAP_COLS-1
    xor edx, edx
    mov ecx, MAP_COLS
    div rcx
    mov [m_s], rax
    mov rcx, rax
    mov rax, [gn]
    xor edx, edx
    div rcx
    mov [m_cols], rax
    mov rax, [gn]
    add rcx, rcx
    xor edx, edx
    div rcx
    mov [m_rows], rax
    mov rdi, [m_cols]
    imul rdi, [m_rows]
    call alloc
    mov [mapbuf], rax
    xor r12d, r12d                  ; row
.r:
    cmp r12, [m_rows]
    jae .route
    xor r13d, r13d                  ; col
.c:
    cmp r13, [m_cols]
    jae .rn
    ; the cell in the middle of this character
    mov rax, r13
    imul rax, [m_s]
    mov rcx, [m_s]
    shr rcx, 1
    add rax, rcx
    mov rbx, rax                    ; gx
    mov rax, r12
    imul rax, [m_s]
    add rax, rax
    add rax, [m_s]
    mov rdx, [gn]
    dec rdx
    sub rdx, rax                    ; gz, counted from the south
    mov rcx, rdx
    imul rcx, [gn]
    add rcx, rbx
    mov rsi, [blocked]
    mov r8b, '.'
    cmp byte [rsi+rcx], 0
    je .put
    mov eax, ebx
    call cell_xz
    call height
    movsd xmm1, [hwater]
    addsd xmm1, [k_wet]
    mov r8b, '~'
    comisd xmm0, xmm1
    jbe .put
    mov r8b, '^'
.put:
    mov rax, r12
    imul rax, [m_cols]
    add rax, r13
    add rax, [mapbuf]
    mov [rax], r8b
    inc r13
    jmp .c
.rn:
    inc r12
    jmp .r
.route:
    cmp dword [found], 0
    je .print
    mov eax, '*'
    call mark_route
    movsd xmm0, [pa_x]
    movsd xmm1, [pa_z]
    call map_index
    test rax, rax
    js .g
    add rax, [mapbuf]
    mov byte [rax], 'a'
.g:
    mov rax, [wp_n]
    dec rax
    shl rax, 4
    add rax, [wp]
    movsd xmm0, [rax]
    movsd xmm1, [rax+8]
    call map_index
    test rax, rax
    js .print
    add rax, [mapbuf]
    mov byte [rax], 'x'
.print:
    mov al, 10
    call put_ch
    xor r12d, r12d
.pr:
    cmp r12, [m_rows]
    jae .legend
    xor r13d, r13d
.pc:
    cmp r13, [m_cols]
    jae .prn
    mov rax, r12
    imul rax, [m_cols]
    add rax, r13
    add rax, [mapbuf]
    mov al, [rax]
    call put_ch
    inc r13
    jmp .pc
.prn:
    mov al, 10
    call put_ch
    inc r12
    jmp .pr
.legend:
    mov rdi, s_legend
    call put_s
    pop r13
    pop r12
    pop rbx
    ret

; ---- the picture ----

; edi = r, esi = g, edx = b -> next pixel
%macro PIX 3
    mov byte [rdi], %1
    mov byte [rdi+1], %2
    mov byte [rdi+2], %3
%endmacro

; xmm0 = 0..1 -> eax = lo + t * (hi - lo). ecx = lo, edx = hi
lerp:
    cvtsi2sd xmm1, ecx
    cvtsi2sd xmm2, edx
    subsd xmm2, xmm1
    mulsd xmm2, xmm0
    addsd xmm2, xmm1
    cvttsd2si eax, xmm2
    ret

draw_ppm:
    push rbx
    push r12
    push r13
    push r14
    ; highest point, for the shading
    mov rcx, [hn]
    imul rcx, rcx
    mov rsi, [hdata]
    xor eax, eax
    xor edx, edx
.mx:
    cmp rdx, rcx
    jae .mxd
    movzx r8d, word [rsi+rdx*2]
    cmp r8d, eax
    jbe .mxn
    mov eax, r8d
.mxn:
    inc rdx
    jmp .mx
.mxd:
    cvtsi2sd xmm0, eax
    mulsd xmm0, [hunit]
    movsd [hmax], xmm0
    mov rdi, [gn]
    imul rdi, rdi
    imul rdi, rdi, 3
    add rdi, 64
    call alloc
    mov [ppm_px], rax
    xor r12d, r12d                  ; row, north first
.r:
    cmp r12, [gn]
    jae .route
    xor r13d, r13d
.c:
    cmp r13, [gn]
    jae .rn
    mov rdx, [gn]
    dec rdx
    sub rdx, r12                    ; gz
    mov r14, rdx
    imul r14, [gn]
    add r14, r13                    ; cell
    mov eax, r13d
    call cell_xz
    call height
    mov rax, r12
    imul rax, [gn]
    add rax, r13
    imul rax, rax, 3
    mov rdi, [ppm_px]
    add rdi, rax
    movsd xmm1, [hwater]
    comisd xmm0, xmm1
    ja .notsea
    PIX 30, 70, 140
    jmp .cn
.notsea:
    mov rsi, [blocked]
    cmp byte [rsi+r14], 0
    je .land
    addsd xmm1, [k_wet]
    comisd xmm0, xmm1
    ja .steep
    PIX 90, 140, 190                ; the beach, wet enough to drown in
    jmp .cn
.steep:
    PIX 125, 95, 75
    jmp .cn
.land:
    subsd xmm0, [hwater]            ; how high up, 0..1
    movsd xmm1, [hmax]
    subsd xmm1, [hwater]
    xorpd xmm2, xmm2
    comisd xmm1, xmm2
    jbe .flat
    divsd xmm0, xmm1
    jmp .shade
.flat:
    xorpd xmm0, xmm0
.shade:
    mov ecx, 70
    mov edx, 215
    call lerp
    mov [rdi], al
    mov ecx, 135
    mov edx, 205
    call lerp
    mov [rdi+1], al
    mov ecx, 60
    mov edx, 160
    call lerp
    mov [rdi+2], al
    mov rsi, [edge]
    cmp byte [rsi+r14], 0
    je .cn
    sub byte [rdi], 25              ; next to the edge, a little darker
    sub byte [rdi+1], 25
    sub byte [rdi+2], 25
.cn:
    inc r13
    jmp .c
.rn:
    inc r12
    jmp .r
.route:
    cmp dword [found], 0
    je .write
    call ppm_route
.write:
    call out_flush                  ; the header goes through the same buffer
    mov rdi, [arg_ppm]
    call create_file
    mov ebx, eax
    ; header: P6, size, 255
    mov rdi, s_ppmhead
    call put_s
    mov rax, [gn]
    xor ecx, ecx
    call put_u
    mov al, ' '
    call put_ch
    mov rax, [gn]
    xor ecx, ecx
    call put_u
    mov al, 10
    call put_ch
    mov rax, 255
    xor ecx, ecx
    call put_u
    mov al, 10
    call put_ch
    mov edi, ebx
    mov rsi, obuf
    mov rdx, [olen]
    call write_all
    mov qword [olen], 0
    mov edi, ebx
    mov rsi, [ppm_px]
    mov rdx, [gn]
    imul rdx, rdx
    imul rdx, rdx, 3
    call write_all
    mov rdi, s_wrote
    call put_s
    mov rdi, [arg_ppm]
    call put_s
    mov al, 10
    call put_ch
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; yellow along the route, a white dot for alger, red for where he's headed
ppm_route:
    push rbx
    push r12
    movsd xmm0, [pa_x]
    movsd [seg_ax], xmm0
    movsd xmm0, [pa_z]
    movsd [seg_az], xmm0
    xor ebx, ebx
.seg:
    cmp rbx, [wp_n]
    jae .dots
    mov rax, rbx
    shl rax, 4
    add rax, [wp]
    movsd xmm2, [rax]
    movsd xmm3, [rax+8]
    movsd xmm0, [seg_ax]
    movsd xmm1, [seg_az]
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
    cvttsd2si rax, xmm2
    inc rax
    mov [lc_n], rax
    xor r12d, r12d
.p:
    cmp r12, [lc_n]
    ja .pn
    cvtsi2sd xmm2, r12
    cvtsi2sd xmm3, qword [lc_n]
    divsd xmm2, xmm3
    movsd xmm0, [lc_dx]
    mulsd xmm0, xmm2
    addsd xmm0, [lc_ax]
    movsd xmm1, [lc_dz]
    mulsd xmm1, xmm2
    addsd xmm1, [lc_az]
    call pixel_at
    PIX 255, 210, 0
    inc r12
    jmp .p
.pn:
    mov rax, rbx
    shl rax, 4
    add rax, [wp]
    movsd xmm0, [rax]
    movsd [seg_ax], xmm0
    movsd xmm0, [rax+8]
    movsd [seg_az], xmm0
    inc rbx
    jmp .seg
.dots:
    movsd xmm0, [pa_x]
    movsd xmm1, [pa_z]
    mov r8d, 255
    mov r9d, 255
    mov r10d, 255
    call dot
    mov rax, [wp_n]
    dec rax
    shl rax, 4
    add rax, [wp]
    movsd xmm0, [rax]
    movsd xmm1, [rax+8]
    mov r8d, 230
    mov r9d, 30
    mov r10d, 30
    call dot
    pop r12
    pop rbx
    ret

; xmm0, xmm1 = x, z -> rdi = that pixel
pixel_at:
    call cell_of
    mov rcx, [gn]
    dec rcx
    sub rcx, rdx
    imul rcx, [gn]
    add rcx, rax
    imul rcx, rcx, 3
    mov rdi, [ppm_px]
    add rdi, rcx
    ret

; xmm0, xmm1 = x, z, r8/r9/r10 = colour. a 5 x 5 blob
dot:
    push rbx
    push r12
    call cell_of
    mov rbx, rax
    mov r12, rdx
    mov r11, -2
.z:
    cmp r11, 2
    jg .d
    mov rcx, -2
.x:
    cmp rcx, 2
    jg .zn
    lea rax, [rbx+rcx]
    lea rdx, [r12+r11]
    test rax, rax
    js .xn
    test rdx, rdx
    js .xn
    cmp rax, [gn]
    jae .xn
    cmp rdx, [gn]
    jae .xn
    mov rsi, [gn]
    dec rsi
    sub rsi, rdx
    imul rsi, [gn]
    add rsi, rax
    imul rsi, rsi, 3
    add rsi, [ppm_px]
    mov [rsi], r8b
    mov [rsi+1], r9b
    mov [rsi+2], r10b
.xn:
    inc rcx
    jmp .x
.zn:
    inc r11
    jmp .z
.d:
    pop r12
    pop rbx
    ret
