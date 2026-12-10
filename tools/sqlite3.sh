#!/bin/sh
# tools/sqlite3.sh — the repository-level name of Sqlite's reference sqlite3
# CLI (Sqlite/tests/sqlite3.sh, which pins the official sqlite.org build):
# the oracles (tests/db/oracle) and CI call it from the framework root.
exec sh "$(dirname "$0")/../Sqlite/tests/sqlite3.sh" "$@"
