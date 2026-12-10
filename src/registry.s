// ============================================================================
//  The SQL engine's registrations (include/registry.inc): its console
//  commands and its per-thread cleanup.
// ============================================================================
.include "ingot.inc"

HOOK HOOK_THREAD_EXIT, 20, _sqlite_t_exit_hook  /* free the thread's SQL block (after Database's, 10) */

COMMAND "db:sql", _sqlite_cli_command  /* run SQL from a file / stdin (Api) */
COMMAND "db:dump", _sqlite_db_dump_command  /* every b-tree as JSON lines (Dump) */
// hidden test hooks, driven by tests/db/run.sh
COMMAND_SYM _sqlite_fn_name, _sqlite_fn_command  /* SQL function library (FuncTest) */
COMMAND_SYM _sqlite_btw_name, _sqlite_btw_command  /* storage write layer (WriteTest) */
COMMAND_SYM _sqlite_mt_name, _sqlite_mt_command  /* engine threads (ThreadTest) */
COMMAND_SYM _sqlite_prep_name, _sqlite_prep_command  /* kept statements / re-prepare (PrepTest) */
