# ============================================================================
#  `anvil __prep <db> <script>` (hidden, x86-64) — prepared statements kept
#  across other statements on two connections to one file: the D5 test of
#  SQLite's automatic re-prepare (tests/db/run.sh prep:*, oracle
#  tests/db/oracle/run.php prep with two PDO objects). Port of PrepTest.arm64.s.
#
#  Script lines (blank lines and lines starting with # or -- are skipped):
#    a <sql>    run <sql> on connection a now (b <sql>: on b)
#    a+ <sql>   prepare <sql> on a and keep it (an error is printed now)
#    a.         run the oldest kept statement of a
#  Output: one line per run, as `anvil db:sql` prints it (rows, changes or
#  {"error":…}); a failed `+` prints its error line.
# ============================================================================
.include "ingot.inc"
.include "sqlite.inc"
.include "sql.inc"

.equ PQ_MAX, 16                     # kept statements per connection

# locals: [rsp] a: PQ_MAX stmts, [rsp + 128] b, [rsp + 256] a head, a tail,
# b head, b tail; then:
.equ PQ_LLEN, 288                   # the line's length
.equ PQ_CONN, 296                   # the line's connection
.equ PQ_QI,   304                   # its queue (0 a, 1 b)

SECTION_CSTRING
    .globl _sqlite_prep_name
_sqlite_prep_name: .asciz "__prep"

SECTION_TEXT

# int _sqlite_prep_command(argc, argv)
#   rbx script cursor, r12 bytes left, r13 conn a, r14 conn b, r15 line ptr
FN _sqlite_prep_command
    ENTER 320
    cmp rdi, 4
    jl 90f
    mov rbx, rsi                    # argv, for now
    xor eax, eax
1:  mov qword ptr [rsp + rax], 0
    add rax, 8
    cmp rax, 288
    jb 1b
    call _core_arena_reset
    call _sqlite_t_get
    test rax, rax
    jz 91f
    mov rdi, qword ptr [rbx + 24]
    call _core_file_read_heap
    test rax, rax
    jz 92f
    mov r15, rbx                    # argv
    mov rbx, rax
    mov r12, rdx
    mov rdi, qword ptr [r15 + 16]
    call _sqlite_open
    test rdx, rdx
    jnz 93f
    mov r13, rax
    mov rdi, qword ptr [r15 + 16]
    call _sqlite_open
    test rdx, rdx
    jnz 93f
    mov r14, rax
    # --- one line ----------------------------------------------------------
10: test r12, r12
    jz 80f
    mov r15, rbx
    xor ecx, ecx
11: cmp rcx, r12
    jae 12f
    cmp byte ptr [rbx + rcx], 10
    je 12f
    inc rcx
    jmp 11b
12: mov qword ptr [rsp + PQ_LLEN], rcx
    inc rcx                         # past the newline
    cmp rcx, r12
    cmova rcx, r12
    add rbx, rcx
    sub r12, rcx
    mov rcx, qword ptr [rsp + PQ_LLEN]
    test rcx, rcx                   # strip a CR
    jz 10b
    cmp byte ptr [r15 + rcx - 1], 13
    jne 13f
    dec rcx
    mov qword ptr [rsp + PQ_LLEN], rcx
13: test rcx, rcx
    jz 10b
    movzx eax, byte ptr [r15]
    cmp eax, '#'
    je 10b
    cmp eax, '-'
    je 10b
    mov qword ptr [rsp + PQ_CONN], r13  # the connection, its queue
    mov qword ptr [rsp + PQ_QI], 0
    cmp eax, 'a'
    je 14f
    cmp eax, 'b'
    jne 95f
    mov qword ptr [rsp + PQ_CONN], r14
    mov qword ptr [rsp + PQ_QI], 1
14: mov eax, 32                     # the operation
    cmp rcx, 1
    jbe 15f
    movzx eax, byte ptr [r15 + 1]
15: cmp eax, '.'
    je 40f
    cmp eax, '+'
    je 30f
    cmp eax, 32
    jne 95f
    # a <sql>: prepare and run now
    mov rdi, qword ptr [rsp + PQ_CONN]
    lea rsi, [r15 + 2]
    lea rdx, [rcx - 2]
    call _sqlite_prepare
    mov rdi, qword ptr [rsp + PQ_CONN]
    mov rsi, rax
    test rdx, rdx
    jz 16f
    xor esi, esi                    # a compile error
16: xor edx, edx
    call _sqlite_print_stmt
    jmp 10b
    # a+ <sql>: prepare and keep
30: cmp rcx, 3
    jb 95f
    mov rdi, qword ptr [rsp + PQ_CONN]
    lea rsi, [r15 + 3]
    lea rdx, [rcx - 3]
    call _sqlite_prepare
    test rdx, rdx
    jz 31f
    mov rdi, qword ptr [rsp + PQ_CONN]
    xor esi, esi
    xor edx, edx
    call _sqlite_print_stmt
    jmp 10b
31: mov r8, qword ptr [rsp + PQ_QI]  # queue tail
    mov r9, r8
    shl r9, 4
    lea r9, [rsp + r9 + 256]
    mov r10, qword ptr [r9 + 8]
    cmp r10, PQ_MAX
    jae 95f
    shl r8, 7
    add r8, rsp
    mov qword ptr [r8 + r10 * 8], rax
    inc r10
    mov qword ptr [r9 + 8], r10
    jmp 10b
    # a.: run the oldest kept statement
40: mov r8, qword ptr [rsp + PQ_QI]
    mov r9, r8
    shl r9, 4
    lea r9, [rsp + r9 + 256]
    mov r10, qword ptr [r9]         # head
    cmp r10, qword ptr [r9 + 8]     # tail
    jae 95f
    shl r8, 7
    add r8, rsp
    mov rsi, qword ptr [r8 + r10 * 8]
    inc r10
    mov qword ptr [r9], r10
    mov rdi, qword ptr [rsp + PQ_CONN]
    xor edx, edx
    call _sqlite_print_stmt
    jmp 10b
    # --- done ------------------------------------------------------------
80: mov rdi, r13
    call _sqlite_close
    mov rdi, r14
    call _sqlite_close
    xor eax, eax
    LEAVE
90: LSTR rdi, "Usage: anvil __prep <db> <script>\n"
    jmp 98f
91: LSTR rdi, "__prep: out of memory\n"
    jmp 98f
92: LSTR rdi, "__prep: cannot read the script\n"
    jmp 98f
93: LSTR rdi, "__prep: cannot open the database\n"
    jmp 98f
95: LSTR rdi, "__prep: bad script line\n"
98: call _core_eprint_cstr
    mov eax, 1
    LEAVE
