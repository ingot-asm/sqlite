#!/bin/sh
# Build every tests/db/fixtures/<name>.sql into fixtures/build/<name>.sqlite
# with the real sqlite3 CLI (only when the .sql is newer). Both oracle and
# tests/db/run.sh call this; build/ is git-ignored.
#
#   tests/db/fixtures/build.sh   (the CLI comes from tools/sqlite3.sh; SQLITE3= overrides)
cd "$(dirname "$0")" || exit 1
SQLITE3=$(../../../tools/sqlite3.sh) || exit 1
mkdir -p build
# rebuild everything when the CLI changes (its version and build options shape the files)
stamp=$("$SQLITE3" --version)
if [ "$(cat build/.sqlite3 2>/dev/null)" != "$stamp" ]; then
    rm -f build/*.sqlite
    printf '%s\n' "$stamp" > build/.sqlite3
fi
for sql in *.sql; do
    db=build/${sql%.sql}.sqlite
    [ -f "$db" ] && [ "$db" -nt "$sql" ] && continue
    rm -f "$db"
    "$SQLITE3" -bail "$db" < "$sql" || { rm -f "$db"; echo "fixtures: $sql failed" >&2; exit 1; }
done
