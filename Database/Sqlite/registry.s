// ============================================================================
//  The SQL engine's registrations (include/registry.inc): its console
//  commands and its per-thread cleanup.
// ============================================================================
.include "ingot.inc"

HOOK HOOK_THREAD_EXIT, 20, _sqlt_exit_hook  /* free the thread's SQL block (after Database's, 10) */

COMMAND "db:sql", _sql_cli_command  /* run SQL from a file / stdin (Api) */
COMMAND "db:dump", _db_dump_command  /* every b-tree as JSON lines (Dump) */
// hidden test hooks, driven by tests/db/run.sh
COMMAND_SYM _sqlfn_name, _sqlfn_command  /* SQL function library (FuncTest) */
COMMAND_SYM _btw_name, _btw_command  /* storage write layer (WriteTest) */
COMMAND_SYM _mt_name, _mt_command  /* engine threads (ThreadTest) */
COMMAND_SYM _prep_name, _prep_command  /* kept statements / re-prepare (PrepTest) */
