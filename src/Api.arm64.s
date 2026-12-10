// ============================================================================
//  SQL engine driver API (AArch64) — databases and prepared statements in
//  the shape of SQLite's C API, for the PDO-like layer (D5) and `db:sql`.
//  Contract: framework/View/ENGINE.md, "SQL engine" → "Driver API".
//
//    (db, err)         _sqlite_open(path)              read-only (D3)
//    void              _sqlite_close(db)
//    (stmt, err)       _sqlite_prepare(db, sql, len)   one statement (a trailing ; ok)
//    err               _sqlite_bind(stmt, idx, t, a, b)   1-based
//    int               _sqlite_bind_count(stmt)
//    int               _sqlite_bind_index(stmt, name_ptr, name_len)   0 = none
//    SQ_ROW|SQ_DONE|err _sqlite_step(stmt)
//    int               _sqlite_column_count(stmt)
//    (t,a,b)           _sqlite_column(stmt, i)
//    (ptr, len)        _sqlite_column_name(stmt, i)
//    void              _sqlite_reset(stmt) / _sqlite_finalize(stmt)
//    cstr / int        _sqlite_errmsg(db) / _sqlite_errcode(db)
//    bool              _sqlite_readonly(stmt)
//    int               _sqlite_cli(path, sql, len)     db:sql (exit status)
//    err               _sqlite_exec(db, sql, len)      D5: every statement (PDO::exec)
//    void              _sqlite_print_stmt(db, stmt, flags)  db:sql's output of one statement
//
//  Statements live in the request arena. A query runs entirely at its first
//  _sqlite_step (under one read lock); the rows are then handed out one by one.
// ============================================================================
.include "ingot.inc"
.include "sqlite.inc"
.include "sql.inc"
.include "sqlthread.inc"

SECTION_CSTRING
l_err1:   .asciz "SQLSTATE[HY000]: General error: "
l_st12:   .asciz "SQLSTATE[42S02]: Base table or view not found: "
l_st9:    .asciz "SQLSTATE[01002]: Disconnect error: "
l_st22:   .asciz "SQLSTATE[HYC00]: Optional feature not implemented: "
l_st18:   .asciz "SQLSTATE[22001]: String data, right truncated: "
l_st19:   .asciz "SQLSTATE[23000]: Integrity constraint violation: "
l_space:  .asciz " "
l_error:  .asciz "error"
l_chg1:   .asciz "{\"changes\":"
l_chg2:   .asciz ",\"last_insert_id\":\""
l_chg3:   .asciz "\"}\n"
l_kcreate: .asciz "create"
l_ktemp:  .asciz "temp"
l_ktemporary: .asciz "temporary"
l_ktrigger: .asciz "trigger"
l_kend:   .asciz "end"
l_nl:     .asciz "\n"
l_column: .asciz "column"

// SQL_CATCH label — errors thrown below this frame resume at label (sp, fp
// as they are here)
.macro SQL_CATCH label
    LAQ x9, SQT_JMP
    mov x10, sp
    stp x10, x29, [x9]
    adr x10, \label
    str x10, [x9, #16]
.endm

SECTION_DATA
    .p2align 3
l_st_tab: .quad 12, l_st12, 9, l_st9, 22, l_st22, 18, l_st18, 19, l_st19, 0, 0

SECTION_TEXT

// (db, err) _sqlite_open(path)
FN _sqlite_open
    ENTER
    mov x20, x0
    mov x1, #PGF_READWRITE          // read-write; read-only when that fails
    bl _sqlite_pager_open
    mov x21, #1
    cbz x1, 1f
    mov x0, x20
    mov x1, #0
    bl _sqlite_pager_open
    mov x21, #0
    cbnz x1, 9f
1:  mov x19, x0
    mov x0, #DB_SIZE
    bl _core_heap_alloc
    cbz x0, 8f
    mov x9, #0                      // zeroed
2:  str xzr, [x0, x9]
    add x9, x9, #8
    cmp x9, #DB_SIZE
    b.lo 2b
    str x19, [x0, #DB_PAGER]
    str x21, [x0, #DB_RW]
    mov x9, #2                      // synchronous = FULL
    str x9, [x0, #DB_SYNC]
    mov x9, #DB_DEFAULT_BUSYTO      // busy_timeout: PDO's 60 s default
    str x9, [x0, #DB_BUSYTO]
    str x9, [x19, #PG_BUSYTO]
    mov x1, #0
    LEAVE
8:  mov x0, x19
    bl _sqlite_pager_close
    mov x0, #0
    mov x1, #SQ_NOMEM
9:  mov x0, #0
    LEAVE

// void _sqlite_close(db)
FN _sqlite_close
    cbz x0, 9f
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x19, [sp, #16]
    mov x19, x0
    ldr x0, [x19, #DB_PAGER]
    bl _sqlite_pager_close
    mov x0, x19
    bl _core_heap_free
    ldr x19, [sp, #16]
    ldp x29, x30, [sp], #32
9:  ret

// cstr _sqlite_errmsg(db) / int _sqlite_errcode(db)
FN _sqlite_errmsg
    ldr x0, [x0, #DB_ERRMSG]
    cbnz x0, 1f
    LA x0, l_notanerror
1:  ret
FN _sqlite_errcode
    ldr x0, [x0, #DB_ERRCODE]
    ret

SECTION_CSTRING
l_notanerror: .asciz "not an error"
SECTION_TEXT

// void begin_ctx(st, db) — the statement's context is the current one
begin_ctx:
    add x9, x0, #ST_CTX
    STQ x9, SQT_CTX, x10
    str xzr, [x9, #CTX_ERR]
    mov x10, #SQ_ERROR
    str x10, [x9, #CTX_ERRCODE]
    str x1, [x9, #CTX_DB]
    str xzr, [x9, #CTX_STEPS]
    STQ x1, SQT_DB, x10
    STQ x0, SQT_STMT, x10
    ret

// bool stmt_nolock(kind, node) — leaf; BEGIN, COMMIT / END, ROLLBACK,
// SAVEPOINT, RELEASE, ROLLBACK TO (_sqlite_parse's result): they take the
// locks they need themselves
stmt_nolock:
    cmp x0, #STK_WRITE
    b.ne 8f
    cbz x1, 8f
    ldr x9, [x1, #WS_KIND]
    sub x9, x9, #WSK_BEGIN
    cmp x9, #(WSK_ROLLBACKTO - WSK_BEGIN)
    cset x0, ls
    ret
8:  mov x0, #0
    ret

// err read_lock(db)
read_lock:
    ldr x0, [x0, #DB_PAGER]
    b _sqlite_pager_begin_read

// (stmt, err) _sqlite_prepare(db, sql, len)
FN _sqlite_prepare
    ENTER
    mov x19, x0                     // phase T: this thread's SQL block
    mov x20, x1
    mov x21, x2
    bl _sqlite_t_get
    cbz x0, 97f
    mov x0, x19
    mov x1, x20
    mov x2, x21
    STQ x0, SQT_AP_DB, x9
    STQ x1, SQT_AP_SQL, x9
    STQ x2, SQT_AP_LEN, x9
    str xzr, [x0, #DB_ERRMSG]
    str xzr, [x0, #DB_ERRCODE]
    mov x0, #ST_SIZE
    bl _core_arena_alloc
    cbz x0, 97f
    mov x19, x0
    mov x1, #0                      // zero it
1:  cmp x1, #ST_SIZE
    b.hs 2f
    str xzr, [x19, x1]
    add x1, x1, #8
    b 1b
2:  STQ x19, SQT_AP_ST, x9
    LDQ x20, SQT_AP_DB
    str x20, [x19, #ST_DB]
    LDQ x9, SQT_AP_SQL
    str x9, [x19, #ST_SQL]
    LDQ x9, SQT_AP_LEN
    str x9, [x19, #ST_SQLLEN]
    mov x0, x19
    mov x1, x20
    bl begin_ctx
    SQL_CATCH 90f
    mov x0, x20
    bl _sqlite_resolve_reset
    LDQ x0, SQT_AP_SQL
    LDQ x1, SQT_AP_LEN
    bl _sqlite_lex
    bl _sqlite_parse
    mov x21, x0
    mov x22, x1
    LDQ x19, SQT_AP_ST
    mov x0, x21                     // phase T: transaction control needs no
    mov x1, x22                     // lock (as SQLite: a ROLLBACK must work
    bl stmt_nolock                  // while another connection writes)
    str x0, [x19, #ST_NOLOCK]
    cbnz x0, 3f
    mov x0, x20
    bl read_lock
    cbz x0, 3f
    mov x19, x0
    bl _sqlite_errstr
    mov x1, x0
    mov x0, x19
    bl _sqlite_throw_code
3:  mov x0, x21
    mov x1, x22
    LDQ x19, SQT_AP_ST
    str x0, [x19, #ST_KIND]
    cmp x0, #STK_SELECT
    b.eq 10f
    cmp x0, #STK_PRAGMA
    b.eq 20f
    cmp x0, #STK_WRITE
    b.ne 80f
    str x1, [x19, #ST_SEL]          // INSERT / UPDATE / DELETE / DDL / BEGIN ...
    mov x0, x19
    bl _sqlite_w_prepare
    b 80f
10: str x1, [x19, #ST_SEL]
    mov x0, x1
    bl _sqlite_resolve
    LDQ x19, SQT_AP_ST
    ldr x9, [x19, #ST_SEL]
    ldr x10, [x9, #SL_NCOL]
    str x10, [x19, #ST_NCOL]
    ldr x10, [x9, #SL_NAMES]
    str x10, [x19, #ST_NAMES]
    b 80f
20: // PRAGMA name [= value | (value)]
    str x1, [x19, #ST_PRAGMA]
    LDQ x9, SQT_PS_PRAGMA_ARG
    str x9, [x19, #ST_PARG]
    LDQ x9, SQT_PS_PRAGMA_EQ
    cbz x9, 21f
    mov x9, #STK_WRITE              // a setting (ST_SEL 0): Txn
    str x9, [x19, #ST_KIND]
    mov x0, x19
    bl _sqlite_w_prepare
    b 80f
21: mov x0, x19                     // settings Txn keeps (journal_mode ...)
    bl _sqlite_w_pragma_read
    cbnz x0, 80f
    ldr x1, [x19, #ST_PRAGMA]
    ldp x0, x1, [x1, #TK_PTR]
    bl _sqlite_pragma_find
    str x0, [x19, #ST_PSCHEMA]      // (the pragma id)
    cbz x0, 80f                     // unknown: no columns, no rows
    mov x0, x1
    bl _sqlite_cols_from
    mov x20, x0
    mov x21, x1
    str x21, [x19, #ST_NCOL]
    lsl x0, x21, #4
    bl _sqlite_alloc
    str x0, [x19, #ST_NAMES]
    mov x9, #0
22: cmp x9, x21
    b.hs 80f
    mov x10, #CO_SIZE
    madd x10, x9, x10, x20
    ldp x11, x12, [x10, #CO_NAME]
    add x13, x0, x9, lsl #4
    stp x11, x12, [x13]
    add x9, x9, #1
    b 22b
80: // parameters
    LDQ x19, SQT_AP_ST
    LDQ x9, SQT_PS_NPARAM
    str x9, [x19, #ST_NPARAM]
    add x0, x9, #1
    mov x10, #SLOT_SIZE
    mul x0, x0, x10
    bl _sqlite_alloc
    str x0, [x19, #ST_PARAMS]
    LDQ x9, SQT_PS_PNAMES
    str x9, [x19, #ST_PNAMES]
    ldr x9, [x19, #ST_NOLOCK]       // D5: the schema generation it was
    cbnz x9, 81f                    // compiled against (_sqlite_step re-prepares
    LDQ x0, SQT_AP_DB               // when it moved)
    ldr x0, [x0, #DB_PAGER]
    bl _sqlite_schema_get
    LDQ x19, SQT_AP_ST
    LDQ x0, SQT_AP_DB
    ldr x0, [x0, #DB_PAGER]
    ldr x9, [x0, #PG_SCHEMA_GEN]
    str x9, [x19, #ST_SGEN]
81: LDQ x0, SQT_AP_DB
    ldr x0, [x0, #DB_PAGER]
    bl _sqlite_pager_end_read
    LDQ x0, SQT_AP_ST
    mov x1, #0
    LEAVE
90: // an error
    LDQ x0, SQT_AP_DB
    ldr x0, [x0, #DB_PAGER]
    bl _sqlite_pager_end_read
    LDQ x19, SQT_AP_ST
    LDQ x20, SQT_AP_DB
    add x9, x19, #ST_CTX
    ldr x10, [x9, #CTX_ERR]
    ldr x11, [x9, #CTX_ERRCODE]
    str x10, [x20, #DB_ERRMSG]
    str x11, [x20, #DB_ERRCODE]
    mov x0, #0
    mov x1, x11
    LEAVE
97: mov x0, #0
    mov x1, #SQ_NOMEM
    LEAVE

// int _sqlite_bind_count(stmt)
FN _sqlite_bind_count
    ldr x0, [x0, #ST_NPARAM]
    ret

// int _sqlite_bind_index(stmt, ptr, len) — :name / @name / $name (with its
// prefix, as SQLite's sqlite3_bind_parameter_index)
FN _sqlite_bind_index
    ENTER
    mov x19, x0
    mov x20, x1
    mov x21, x2
    ldr x22, [x19, #ST_PNAMES]      // (D5: entry i - 1 names parameter i)
    cbz x22, 8f
    mov x23, #1
1:  ldr x9, [x22, #L_N]
    cmp x23, x9
    b.hi 8f
    ldr x10, [x22, #L_DATA]
    sub x11, x23, #1
    ldr x24, [x10, x11, lsl #3]
    cbz x24, 2f
    ldp x0, x1, [x24, #TK_PTR]
    cmp x1, x21
    b.ne 2f
    mov x1, x20
    mov x2, x21
    bl _core_mem_eq
    cbnz x0, 9f
2:  add x23, x23, #1
    b 1b
8:  mov x23, #0
9:  mov x0, x23
    LEAVE

// err _sqlite_bind(stmt, idx, t, a, b)
FN _sqlite_bind
    cmp x1, #1
    b.lt 8f
    ldr x9, [x0, #ST_NPARAM]
    cmp x1, x9
    b.gt 8f
    ldr x9, [x0, #ST_PARAMS]
    mov x10, #SLOT_SIZE
    madd x9, x1, x10, x9
    stp x2, x3, [x9]
    str x4, [x9, #16]
    mov x0, #0
    ret
8:  mov x0, #SQ_RANGE
    ret

// int _sqlite_column_count(stmt)
FN _sqlite_column_count
    ldr x0, [x0, #ST_NCOL]
    ret

// (ptr, len) _sqlite_column_name(stmt, i)
FN _sqlite_column_name
    ldr x9, [x0, #ST_NAMES]
    add x9, x9, x1, lsl #4
    ldp x0, x1, [x9]
    ret

// (t,a,b) _sqlite_column(stmt, i) — never V_UNDEF, never a subtype (V_JSON)
FN _sqlite_column
    ldr x9, [x0, #ST_ROW]
    cbz x9, 8f
    mov x10, #SLOT_SIZE
    madd x9, x1, x10, x9
    ldp x0, x1, [x9]
    ldr x2, [x9, #16]
    cmn x0, #1
    b.ne 1f
    mov x0, #V_NULL
1:  cmp x0, #V_JSON
    b.ne 2f
    mov x0, #V_STR
2:  ret
8:  mov x0, #V_NULL
    mov x1, #0
    mov x2, #0
    ret

// bool _sqlite_readonly(stmt)
FN _sqlite_readonly
    ldr x9, [x0, #ST_KIND]
    cmp x9, #STK_WRITE
    cset x0, ne
    ret

// void _sqlite_reset(stmt)
FN _sqlite_reset
    str xzr, [x0, #ST_STATE]
    str xzr, [x0, #ST_RS]
    str xzr, [x0, #ST_POS]
    str xzr, [x0, #ST_ROW]
    ret

// void _sqlite_finalize(stmt)
FN _sqlite_finalize
    ret

// int _sqlite_step(stmt)
//   D5: a fresh statement whose schema generation moved since it was
//   compiled (another statement or connection changed the schema) is
//   compiled again from its SQL text with its bindings kept, as SQLite's
//   sqlite3_step does on SQLITE_SCHEMA (at most SQL_MAX_REPREPARE times; a
//   compile error is the step's error).
.equ SQL_MAX_REPREPARE, 50
FN _sqlite_step
    ENTER
    mov x19, x0
    mov x22, #0                     // re-prepares so far
0:  ldr x9, [x19, #ST_STATE]
    cbnz x9, 50f
    bl _sqlite_t_get                    // phase T: this thread's SQL block
    cbz x0, 98f
    STQ x19, SQT_AP_ST, x9
    ldr x20, [x19, #ST_DB]
    STQ x20, SQT_AP_DB, x9
    str xzr, [x20, #DB_ERRMSG]
    str xzr, [x20, #DB_ERRCODE]
    mov x0, x19
    mov x1, x20
    bl begin_ctx
    mov x9, #1
    str x9, [x19, #ST_STATE]
    LDQ x9, SQT_GEN
    add x9, x9, #1
    STQ x9, SQT_GEN, x10
    SQL_CATCH 90f
    ldr x9, [x19, #ST_NOLOCK]
    cbnz x9, 1f
    mov x0, x20
    bl read_lock
    cbz x0, 1f
    mov x21, x0
    bl _sqlite_errstr
    mov x1, x0
    mov x0, x21
    bl _sqlite_throw_code
1:  LDQ x19, SQT_AP_ST
    ldr x9, [x19, #ST_NOLOCK]       // D5: compiled against this schema?
    cbnz x9, 11f
    ldr x0, [x20, #DB_PAGER]
    bl _sqlite_schema_get
    cbz x1, 12f
    mov x21, x1
    mov x0, x1
    bl _sqlite_errstr
    mov x1, x0
    mov x0, x21
    bl _sqlite_throw_code
12: LDQ x19, SQT_AP_ST
    ldr x9, [x20, #DB_PAGER]
    ldr x9, [x9, #PG_SCHEMA_GEN]
    ldr x10, [x19, #ST_SGEN]
    cmp x9, x10
    b.eq 11f
    ldr x0, [x20, #DB_PAGER]        // stale: compile it again
    bl _sqlite_pager_end_read
    add x22, x22, #1
    cmp x22, #SQL_MAX_REPREPARE
    b.hi 13f
    mov x0, x19
    bl reprepare
    cbnz x0, 14f
    str xzr, [x19, #ST_STATE]
    b 0b
13: mov x0, x20                     // SQLITE_SCHEMA
    mov x1, #SQ_SCHEMA
    LSTR x2, "database schema has changed"
    str x2, [x0, #DB_ERRMSG]
    str x1, [x0, #DB_ERRCODE]
    mov x0, x1
14: mov x9, #2                      // the compile error (DB_ERRMSG is set)
    str x9, [x19, #ST_STATE]
    str xzr, [x19, #ST_RS]
    LEAVE
11: ldr x9, [x19, #ST_KIND]
    cmp x9, #STK_SELECT
    b.eq 10f
    cmp x9, #STK_PRAGMA
    b.eq 20f
    cmp x9, #STK_WRITE
    b.eq 25f
    mov x0, #0                      // nothing to run
    b 30f
25: mov x0, x19                     // writes: Txn
    bl _sqlite_w_run
    b 30f
10: ldr x0, [x19, #ST_SEL]
    bl _sqlite_run
    b 30f
20: ldr x0, [x19, #ST_PSCHEMA]
    cbz x0, 30f
    ldr x9, [x19, #ST_PARG]
    mov x1, #0
    mov x2, #0
    cbz x9, 21f
    ldp x1, x2, [x9, #TK_PTR]
21: bl _sqlite_pragma_run
30: LDQ x19, SQT_AP_ST
    str x0, [x19, #ST_RS]
    str xzr, [x19, #ST_POS]
    LDQ x0, SQT_AP_DB
    ldr x0, [x0, #DB_PAGER]
    bl _sqlite_pager_end_read
    LDQ x19, SQT_AP_ST
50: ldr x9, [x19, #ST_RS]
    cbz x9, 60f
    ldr x10, [x19, #ST_POS]
    ldr x11, [x9, #RS_N]
    cmp x10, x11
    b.hs 60f
    ldr x12, [x9, #RS_ROWS]
    ldr x12, [x12, x10, lsl #3]
    str x12, [x19, #ST_ROW]
    add x10, x10, #1
    str x10, [x19, #ST_POS]
    mov x0, #SQ_ROW
    LEAVE
60: mov x9, #2
    str x9, [x19, #ST_STATE]
    str xzr, [x19, #ST_ROW]
    mov x0, #SQ_DONE
    LEAVE
98: mov x0, #SQ_NOMEM               // no memory for the SQL block
    LEAVE
90: LDQ x19, SQT_AP_ST
    ldr x9, [x19, #ST_KIND]
    cmp x9, #STK_WRITE
    b.ne 91f
    mov x0, x19                     // undo as the conflict mode says
    bl _sqlite_w_fail
91: LDQ x0, SQT_AP_DB
    ldr x0, [x0, #DB_PAGER]
    bl _sqlite_pager_end_read
    LDQ x19, SQT_AP_ST
    LDQ x20, SQT_AP_DB
    add x9, x19, #ST_CTX
    ldr x10, [x9, #CTX_ERR]
    ldr x0, [x9, #CTX_ERRCODE]
    str x10, [x20, #DB_ERRMSG]
    str x0, [x20, #DB_ERRCODE]
    mov x9, #2
    str x9, [x19, #ST_STATE]
    str xzr, [x19, #ST_RS]
    LEAVE

// err reprepare(st) — compile st's SQL again into a new statement, carry
// the bindings over (as many as both have) and take its place
reprepare:
    ENTER
    mov x19, x0
    ldr x0, [x19, #ST_DB]
    ldr x1, [x19, #ST_SQL]
    ldr x2, [x19, #ST_SQLLEN]
    bl _sqlite_prepare
    cbnz x1, 8f
    cbz x0, 7f
    mov x20, x0
    ldr x21, [x19, #ST_NPARAM]
    ldr x9, [x20, #ST_NPARAM]
    cmp x9, x21
    csel x21, x9, x21, lo
    ldr x10, [x19, #ST_PARAMS]
    ldr x11, [x20, #ST_PARAMS]
    mov x12, #SLOT_SIZE
    madd x13, x21, x12, x12         // slots 0 .. n
    mov x9, #0
1:  cmp x9, x13
    b.hs 2f
    ldr x14, [x10, x9]
    str x14, [x11, x9]
    add x9, x9, #8
    b 1b
2:  mov x9, #0                      // the new statement takes st's place
3:  cmp x9, #ST_SIZE
    b.hs 7f
    ldr x14, [x20, x9]
    str x14, [x19, x9]
    add x9, x9, #8
    b 3b
7:  mov x0, #0
    LEAVE
8:  mov x0, x1
    LEAVE

// --------------------------------------------------------------------------
//  db:sql
// --------------------------------------------------------------------------

// len next_stmt(ptr, len) — leaf; bytes up to and excluding the next ';'
// outside quotes and comments (len when there is none)
next_stmt:
    mov x9, #0
1:  cmp x9, x1
    b.hs 9f
    ldrb w10, [x0, x9]
    cmp w10, #';'
    b.eq 9f
    cmp w10, #'-'
    b.ne 3f
    add x11, x9, #1
    cmp x11, x1
    b.hs 8f
    ldrb w12, [x0, x11]
    cmp w12, #'-'
    b.ne 8f
2:  add x9, x9, #1                  // -- to the end of the line
    cmp x9, x1
    b.hs 9f
    ldrb w10, [x0, x9]
    cmp w10, #10
    b.ne 2b
    b 8f
3:  cmp w10, #'/'
    b.ne 5f
    add x11, x9, #1
    cmp x11, x1
    b.hs 8f
    ldrb w12, [x0, x11]
    cmp w12, #'*'
    b.ne 8f
    add x9, x9, #2
4:  cmp x9, x1
    b.hs 9f
    ldrb w10, [x0, x9]
    add x9, x9, #1
    cmp w10, #'*'
    b.ne 4b
    cmp x9, x1
    b.hs 9f
    ldrb w10, [x0, x9]
    cmp w10, #'/'
    b.ne 4b
    b 8f
5:  mov w13, w10                    // quotes: ' " ` and [ ]
    cmp w10, #'['
    b.ne 51f
    mov w13, #']'
    b 52f
51: cmp w10, #39
    b.eq 52f
    cmp w10, #34
    b.eq 52f
    cmp w10, #96
    b.ne 8f
52: add x9, x9, #1
6:  cmp x9, x1
    b.hs 9f
    ldrb w10, [x0, x9]
    cmp w10, w13
    b.ne 7f
    cmp w13, #']'
    b.eq 8f
    add x11, x9, #1                 // doubled quote
    cmp x11, x1
    b.hs 8f
    ldrb w12, [x0, x11]
    cmp w12, w13
    b.ne 8f
    add x9, x9, #2
    b 6b
7:  add x9, x9, #1
    b 6b
8:  add x9, x9, #1
    b 1b
9:  mov x0, x9
    ret

// int _sqlite_changes(db) / rowid _sqlite_last_insert_rowid(db) / _sqlite_total_changes(db)
FN _sqlite_changes
    ldr x0, [x0, #DB_CHANGES]
    ret
FN _sqlite_last_insert_rowid
    ldr x0, [x0, #DB_LASTID]
    ret
FN _sqlite_total_changes
    ldr x0, [x0, #DB_TOTAL]
    ret

// void print_changes(db) — PDO's rowCount() and lastInsertId() as run.php
// prints them
print_changes:
    ENTER
    mov x19, x0
    ldr x0, [x19, #DB_CHANGES]
    bl _sqlite_int_text
    mov x2, x1
    mov x1, x0
    LA x0, l_chg1
    LA x3, l_chg2
    bl _sqlite_msg
    mov x20, x0
    ldr x0, [x19, #DB_LASTID]
    bl _sqlite_int_text
    mov x2, x1
    mov x1, x0
    mov x0, x20
    LA x3, l_chg3
    bl _sqlite_msg
    mov x20, x0
    bl _core_str_len
    mov x2, x0
    mov x1, x20
    mov x0, #1
    bl _core_write_all
    LEAVE

// len stmt_len(ptr, len) — next_stmt, except that a CREATE TRIGGER runs
// to a ';' right after END (sqlite3_complete; run.php's split_sql)
stmt_len:
    ENTER
    mov x19, x0
    mov x20, x1
    mov x21, #0                     // scanned so far
    mov x0, x19
    mov x1, x20
    bl is_trigger
    mov x22, x0
1:  add x0, x19, x21
    sub x1, x20, x21
    bl next_stmt
    add x21, x21, x0
    cbz x22, 9f
    cmp x21, x20
    b.hs 9f
    mov x0, x19                     // the word before the ';' is END?
    mov x1, x21
    bl last_word
    LA x2, l_kend
    bl _sqlite_w_name_eq_cstr
    cbnz x0, 9f
    add x21, x21, #1
    b 1b
9:  mov x0, x21
    LEAVE

// (ptr, len) next_word(ptr, len) — leaf: skip whitespace and comments;
// the identifier-like word there (len 0 when none). x2 = bytes consumed
next_word:
    mov x9, #0
1:  cmp x9, x1
    b.hs 8f
    ldrb w10, [x0, x9]
    cmp w10, #' '
    b.ls 2f
    cmp w10, #'-'
    b.ne 3f
    add x11, x9, #1
    cmp x11, x1
    b.hs 8f
    ldrb w11, [x0, x11]
    cmp w11, #'-'
    b.ne 8f
11: add x9, x9, #1
    cmp x9, x1
    b.hs 8f
    ldrb w10, [x0, x9]
    cmp w10, #10
    b.ne 11b
2:  add x9, x9, #1
    b 1b
3:  cmp w10, #'/'
    b.ne 5f
    add x11, x9, #1
    cmp x11, x1
    b.hs 8f
    ldrb w11, [x0, x11]
    cmp w11, #'*'
    b.ne 8f
    add x9, x9, #2
31: add x11, x9, #1
    cmp x11, x1
    b.hs 8f
    ldrb w10, [x0, x9]
    ldrb w11, [x0, x11]
    add x9, x9, #1
    cmp w10, #'*'
    b.ne 31b
    cmp w11, #'/'
    b.ne 31b
    add x9, x9, #1
    b 1b
5:  mov x12, x9                     // the word
6:  cmp x12, x1
    b.hs 7f
    ldrb w10, [x0, x12]
    cmp w10, #'_'
    b.eq 61f
    cmp w10, #0x80
    b.hs 61f
    sub w11, w10, #'0'
    cmp w11, #9
    b.ls 61f
    orr w11, w10, #0x20
    sub w11, w11, #'a'
    cmp w11, #25
    b.hi 7f
61: add x12, x12, #1
    b 6b
7:  add x13, x0, x9
    sub x1, x12, x9
    mov x2, x12
    mov x0, x13
    ret
8:  add x0, x0, x9
    mov x1, #0
    mov x2, x9
    ret

// bool is_trigger(ptr, len) — CREATE [TEMP | TEMPORARY] TRIGGER
is_trigger:
    ENTER
    mov x19, x0
    mov x20, x1
    bl next_word
    add x19, x19, x2
    sub x20, x20, x2
    LA x2, l_kcreate
    bl _sqlite_w_name_eq_cstr
    cbz x0, 9f
    mov x0, x19
    mov x1, x20
    bl next_word
    add x19, x19, x2
    sub x20, x20, x2
    mov x21, x0
    mov x22, x1
    LA x2, l_ktrigger
    bl _sqlite_w_name_eq_cstr
    cbnz x0, 9f
    mov x0, x21
    mov x1, x22
    LA x2, l_ktemp
    bl _sqlite_w_name_eq_cstr
    cbnz x0, 1f
    mov x0, x21
    mov x1, x22
    LA x2, l_ktemporary
    bl _sqlite_w_name_eq_cstr
    cbz x0, 9f
1:  mov x0, x19
    mov x1, x20
    bl next_word
    LA x2, l_ktrigger
    bl _sqlite_w_name_eq_cstr
9:  LEAVE

// (ptr, len) last_word(ptr, len) — leaf: the identifier-like word ending
// the text (trailing whitespace skipped)
last_word:
    mov x9, x1
1:  cbz x9, 3f
    sub x10, x9, #1
    ldrb w11, [x0, x10]
    cmp w11, #' '
    b.hi 3f
    mov x9, x10
    b 1b
3:  mov x12, x9
4:  cbz x12, 5f
    sub x10, x12, #1
    ldrb w11, [x0, x10]
    orr w13, w11, #0x20
    sub w13, w13, #'a'
    cmp w13, #25
    b.hi 5f
    mov x12, x10
    b 4b
5:  add x0, x0, x12
    sub x1, x9, x12
    ret

// bool blank_stmt(ptr, len) — only whitespace and comments
blank_stmt:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    mov x19, x0
    mov x20, x1
    bl _sqlite_lex
    ldr x9, [x0, #TK_TYPE]
    cmp x9, #T_EOF
    cset x0, eq
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #48
    ret

// void print_line(t, a, b) — json_encode of the value, then "\n"
print_line:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl _core_val_json
    mov x2, x1
    mov x1, x0
    mov x0, #1
    cbz x2, 1f
    bl _core_write_all
1:  mov x0, #1
    LA x1, l_nl
    mov x2, #1
    bl _core_write_all
    ldp x29, x30, [sp], #16
    ret

// cstr _sqlite_sqlstate(code) — leaf: PDO's message prefix for a SQLite
// result code ("SQLSTATE[HY000]: General error: "), as pdo_sqlite maps them
FN _sqlite_sqlstate
    and x0, x0, #0xff
    LA x9, l_st_tab
1:  ldr x10, [x9], #16
    cbz x10, 2f
    cmp x10, x0
    b.ne 1b
    ldur x0, [x9, #-8]
    ret
2:  LA x0, l_err1
    ret

// void print_error(db)
print_error:
    ENTER
    mov x19, x0
    ldr x0, [x19, #DB_ERRCODE]
    bl _sqlite_int_text
    mov x2, x1
    mov x1, x0
    stp x1, x2, [sp, #-16]!
    ldr x0, [x19, #DB_ERRCODE]
    bl _sqlite_sqlstate
    ldp x1, x2, [sp], #16
    LA x3, l_space
    bl _sqlite_msg
    mov x20, x0
    ldr x21, [x19, #DB_ERRMSG]
    mov x0, x21
    bl _core_str_len
    mov x2, x0
    mov x1, x21
    mov x0, x20
    mov x3, #0
    bl _sqlite_msg
    mov x21, x0
    mov x0, #1
    bl _core_arr_new
    mov x20, x0
    mov x0, x21
    bl _core_str_len
    mov x22, x0
    LA x0, l_error
    bl _core_str_len
    mov x3, x0
    mov x0, x20
    mov x1, #V_STR
    LA x2, l_error
    bl _core_arr_slot
    mov x9, #V_STR
    stp x9, x21, [x0]
    str x22, [x0, #16]
    mov x0, #V_ARRAY
    mov x1, x20
    mov x2, #0
    bl print_line
    LEAVE

// void _sqlite_print_stmt(db, stmt, flags) — run a prepared statement and
// print its outcome as db:sql does: the rows as a JSON list of column → value
// maps, {"changes":N,"last_insert_id":"X"} for a statement without columns,
// or {"error":"<PDO message>"}. stmt 0 = print db's last error. flags bit 0:
// reset the arena before printing an error (db:sql; the message is kept)
FN _sqlite_print_stmt
    ENTER
    mov x23, x0
    mov x25, x1
    mov x22, x2
    cbz x25, 70f
    ldr x9, [x25, #ST_NCOL]
    cbnz x9, 2f
    mov x0, x25                     // no columns: {"changes":N,"last_insert_id":"X"}
    bl _sqlite_step
    cmp x0, #SQ_DONE
    b.hi 70f
    cmp x0, #SQ_ROW
    b.lo 70f
    mov x0, x23
    bl print_changes
    b 99f
2:  mov x0, #4                      // the rows: a list of column → value maps
    bl _core_arr_new
    mov x26, x0
3:  mov x0, x25
    bl _sqlite_step
    cmp x0, #SQ_ROW
    b.eq 4f
    cmp x0, #SQ_DONE
    b.ne 70f
    mov x0, #V_ARRAY
    mov x1, x26
    mov x2, #0
    bl print_line
    b 99f
4:  ldr x0, [x25, #ST_NCOL]
    bl _core_arr_new
    mov x27, x0
    mov x28, #0
5:  ldr x9, [x25, #ST_NCOL]
    cmp x28, x9
    b.hs 6f
    mov x0, x25
    mov x1, x28
    bl _sqlite_column_name
    mov x3, x1
    mov x2, x0
    mov x1, #V_STR
    mov x0, x27
    bl _core_arr_slot
    str x0, [sp, #-16]!
    mov x0, x25
    mov x1, x28
    bl _sqlite_column
    cmp x0, #V_BLOB                 // PDO hands BLOBs over as strings
    b.ne 51f
    mov x0, #V_STR
51: ldr x9, [sp], #16
    stp x0, x1, [x9]
    str x2, [x9, #16]
    add x28, x28, #1
    b 5b
6:  mov x0, x26
    bl _core_arr_push
    mov x9, #V_ARRAY
    stp x9, x27, [x0]
    str xzr, [x0, #16]
    b 3b
70: sub sp, sp, #512                 // an error line — on a fresh arena
    ldr x1, [x23, #DB_ERRMSG]       // (an "out of memory" statement may
    mov x9, #0                      // have used all of it): the message
    cbz x1, 72f                     // kept on the stack meanwhile
71: cmp x9, #511
    b.hs 72f
    ldrb w10, [x1, x9]
    strb w10, [sp, x9]
    cbz w10, 73f
    add x9, x9, #1
    b 71b
72: strb wzr, [sp, x9]
73: tbz x22, #0, 74f
    bl _core_arena_reset
74: mov x9, sp
    str x9, [x23, #DB_ERRMSG]
    mov x0, x23
    bl print_error
    str xzr, [x23, #DB_ERRMSG]
    add sp, sp, #512
99: LEAVE

// err _sqlite_exec(db, sql, len) — D5: every statement of the text in turn,
// rows discarded (sqlite3_exec, PDO::exec); the first error stops it and is
// returned (DB_ERRMSG / DB_ERRCODE set). Statements live in the arena.
FN _sqlite_exec
    ENTER
    mov x23, x0
    mov x20, x1
    mov x21, x2
    bl _sqlite_t_get
    cbz x0, 97f
1:  cbz x21, 90f
    mov x0, x20
    mov x1, x21
    bl stmt_len
    mov x24, x0
    mov x0, x20
    mov x1, x24
    bl blank_stmt
    cbnz x0, 80f
    mov x0, x23
    mov x1, x20
    mov x2, x24
    bl _sqlite_prepare
    cbnz x1, 70f
    cbz x0, 80f
    mov x25, x0
2:  mov x0, x25
    bl _sqlite_step
    cmp x0, #SQ_ROW
    b.eq 2b
    cmp x0, #SQ_DONE
    b.ne 71f
80: add x24, x24, #1                // past the ';'
    cmp x24, x21
    csel x24, x21, x24, hi
    add x20, x20, x24
    sub x21, x21, x24
    b 1b
70: mov x0, x1
71: LEAVE
90: mov x0, #0
    LEAVE
97: mov x0, #SQ_NOMEM
    LEAVE

// int _sqlite_cli(path, sql, len)
FN _sqlite_cli
    ENTER
    mov x19, x0
    mov x20, x1
    mov x21, x2
    bl _sqlite_t_get                    // phase T: this thread's SQL block
    cbz x0, 97f
    // the text must outlive the per-statement arena resets
    add x0, x21, #1
    bl _core_heap_alloc
    cbz x0, 97f
    mov x22, x0
    mov x1, x20
    mov x2, x21
    bl _core_mem_copy
    mov x20, x22
    mov x0, x19
    bl _sqlite_open
    cbnz x1, 96f
    mov x23, x0                     // db
1:  cbz x21, 90f
    mov x0, x20
    mov x1, x21
    bl stmt_len
    mov x24, x0                     // this statement's length
    bl _core_arena_reset
    mov x0, x20
    mov x1, x24
    bl blank_stmt
    cbnz x0, 80f
    mov x0, x23
    mov x1, x20
    mov x2, x24
    bl _sqlite_prepare
    cbnz x1, 70f
    mov x1, x0
    mov x0, x23
    mov x2, #1                      // reset the arena before an error line
    bl _sqlite_print_stmt
    b 80f
70: mov x0, x23                     // a compile error
    mov x1, #0
    mov x2, #1
    bl _sqlite_print_stmt
80: add x24, x24, #1                // past the ';'
    cmp x24, x21
    csel x24, x21, x24, hi
    add x20, x20, x24
    sub x21, x21, x24
    b 1b
90: mov x0, x23
    bl _sqlite_close
    mov x0, #0
    LEAVE
96: mov x0, x1
    bl _sqlite_errstr
    mov x19, x0
    LSTR x0, "db:sql: "
    bl _core_eprint_cstr
    mov x0, x19
    bl _core_eprint_cstr
    LA x0, l_nl
    bl _core_eprint_cstr
    mov x0, #1
    LEAVE
97: mov x0, #1
    LEAVE

// ---------------------------------------------------------------------------
//  db:sql <file|-> — reads the SQL text (stdin for "-") and runs it on
//  $DB_DATABASE (default database/database.sqlite) through _sqlite_cli. A
//  `commands` registry entry (Sqlite/registry.s; moved here from the
//  console in phase R).
// ---------------------------------------------------------------------------
FN _sqlite_cli_command
    ENTER
    cmp x0, #3
    b.lt 8f
    ldr x19, [x1, #16]
    bl _core_arena_reset
    mov x0, x19
    LSTR x1, "-"
    bl _core_str_cmp_eq
    cbz x0, 1f
    mov x0, #0                      // stdin, any size (phase M: was 1 MiB)
    bl _core_fd_read_heap
    cbz x0, 7f
    mov x20, x0
    mov x21, x1
    b 3f
1:  mov x0, x19                     // (was _core_file_read: the arena)
    bl _core_file_read_heap
    cbz x0, 7f
    mov x20, x0
    mov x21, x1
3:  LSTR x0, "DB_DATABASE"           // the database: $DB_DATABASE
    bl _getenv
    cbnz x0, 4f
    LSTR x0, "database/database.sqlite"
4:  mov x1, x20
    mov x2, x21
    bl _sqlite_cli                     // Database/Sqlite/Api
    LEAVE
7:  LSTR x0, "db:sql: cannot read "
    bl _core_eprint_cstr
    mov x0, x19
    bl _core_eprint_cstr
    LSTR x0, "\n"
    bl _core_eprint_cstr
    mov x0, #1
    LEAVE
8:  LSTR x0, "Usage: anvil db:sql <file|->\n"
    bl _core_eprint_cstr
    mov x0, #1
    LEAVE
