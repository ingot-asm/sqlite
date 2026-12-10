// ============================================================================
//  `anvil __prep <db> <script>` (hidden, AArch64) — prepared statements kept
//  across other statements on two connections to one file: the D5 test of
//  SQLite's automatic re-prepare (tests/db/run.sh prep:*, oracle
//  tests/db/oracle/run.php prep with two PDO objects).
//
//  Script lines (blank lines and lines starting with # or -- are skipped):
//    a <sql>    run <sql> on connection a now (b <sql>: on b)
//    a+ <sql>   prepare <sql> on a and keep it (an error is printed now)
//    a.         run the oldest kept statement of a
//  Output: one line per run, as `anvil db:sql` prints it (rows, changes or
//  {"error":…}); a failed `+` prints its error line.
// ============================================================================
.include "ingot.inc"
.include "sqlite.inc"
.include "sql.inc"

.equ PQ_MAX, 16                     // kept statements per connection

SECTION_CSTRING
    .globl _sqlite_prep_name
_sqlite_prep_name: .asciz "__prep"

SECTION_TEXT

// int _sqlite_prep_command(argc, argv)
//   x19 script cursor  x20 bytes left  x21 conn a  x22 conn b
//   x23 line ptr  x24 line len   queues on the stack:
//   [sp, #0]  a: PQ_MAX stmts   [sp, #128] b   [sp, #256] a head, a tail,
//   b head, b tail
FN _sqlite_prep_command
    ENTER
    sub sp, sp, #288
    cmp x0, #4
    b.lt 90f
    mov x25, x1
    mov x9, #0
1:  str xzr, [sp, x9]
    add x9, x9, #8
    cmp x9, #288
    b.lo 1b
    bl _core_arena_reset
    bl _sqlite_t_get
    cbz x0, 91f
    ldr x0, [x25, #24]
    bl _core_file_read_heap
    cbz x0, 92f
    mov x19, x0
    mov x20, x1
    ldr x0, [x25, #16]
    bl _sqlite_open
    cbnz x1, 93f
    mov x21, x0
    ldr x0, [x25, #16]
    bl _sqlite_open
    cbnz x1, 93f
    mov x22, x0
    // --- one line ----------------------------------------------------------
10: cbz x20, 80f
    mov x23, x19
    mov x9, #0
11: cmp x9, x20
    b.hs 12f
    ldrb w10, [x19, x9]
    cmp w10, #10
    b.eq 12f
    add x9, x9, #1
    b 11b
12: mov x24, x9
    add x9, x9, #1                  // past the newline
    cmp x9, x20
    csel x9, x20, x9, hi
    add x19, x19, x9
    sub x20, x20, x9
    cbz x24, 10b                    // strip a CR
    sub x9, x24, #1
    ldrb w10, [x23, x9]
    cmp w10, #13
    b.ne 13f
    mov x24, x9
13: cbz x24, 10b
    ldrb w10, [x23]
    cmp w10, #'#'
    b.eq 10b
    cmp w10, #'-'
    b.eq 10b
    mov x26, x21                    // the connection, its queue
    mov x27, #0
    cmp w10, #'a'
    b.eq 14f
    cmp w10, #'b'
    b.ne 95f
    mov x26, x22
    mov x27, #1
14: mov w11, #32                    // the operation
    cmp x24, #1
    b.ls 15f
    ldrb w11, [x23, #1]
15: cmp w11, #'.'
    b.eq 40f
    cmp w11, #'+'
    b.eq 30f
    cmp w11, #32
    b.ne 95f
    // a <sql>: prepare and run now
    add x1, x23, #2
    sub x2, x24, #2
    mov x0, x26
    bl _sqlite_prepare
    mov x9, x0
    mov x0, x26
    mov x2, #0
    cbz x1, 16f
    mov x1, #0
    bl _sqlite_print_stmt
    b 10b
16: mov x1, x9
    bl _sqlite_print_stmt
    b 10b
    // a+ <sql>: prepare and keep
30: cmp x24, #3
    b.lo 95f
    add x1, x23, #3
    sub x2, x24, #3
    mov x0, x26
    bl _sqlite_prepare
    cbz x1, 31f
    mov x0, x26
    mov x1, #0
    mov x2, #0
    bl _sqlite_print_stmt
    b 10b
31: add x9, sp, #256                // queue tail
    add x9, x9, x27, lsl #4
    ldr x10, [x9, #8]
    cmp x10, #PQ_MAX
    b.hs 95f
    lsl x11, x27, #7
    add x11, sp, x11
    str x0, [x11, x10, lsl #3]
    add x10, x10, #1
    str x10, [x9, #8]
    b 10b
    // a.: run the oldest kept statement
40: add x9, sp, #256
    add x9, x9, x27, lsl #4
    ldp x10, x11, [x9]              // head, tail
    cmp x10, x11
    b.hs 95f
    lsl x12, x27, #7
    add x12, sp, x12
    ldr x1, [x12, x10, lsl #3]
    add x10, x10, #1
    str x10, [x9]
    mov x0, x26
    mov x2, #0
    bl _sqlite_print_stmt
    b 10b
    // --- done ------------------------------------------------------------
80: mov x0, x21
    bl _sqlite_close
    mov x0, x22
    bl _sqlite_close
    mov x0, #0
    b 99f
90: LSTR x0, "Usage: anvil __prep <db> <script>\n"
    b 98f
91: LSTR x0, "__prep: out of memory\n"
    b 98f
92: LSTR x0, "__prep: cannot read the script\n"
    b 98f
93: LSTR x0, "__prep: cannot open the database\n"
    b 98f
95: LSTR x0, "__prep: bad script line\n"
98: bl _core_eprint_cstr
    mov x0, #1
99: add sp, sp, #288
    LEAVE
