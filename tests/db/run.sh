#!/bin/sh
# The repository-level db runner (until the split, P1-PLAN.md): the tinker
# cases of Core, Lang, Collections and Database — <Pkg>/tests/cases/<case>.php
# → `anvil tinker --execute=<line>` per line, compared with
# <Pkg>/tests/expected/tinker-<case>.txt — and then the SQLite engine's
# suites, which Sqlite runs itself (Sqlite/tests/run.sh: sql, dump, robust,
# btw, crash, prep, mt). In a package's own repository `ingot test` does the
# same (the cases built in; [test] run for the rest). Goldens: real PHP /
# SQLite via tests/db/oracle/run.php (`make golden`).
#
#   tests/db/run.sh                          native build, every case
#   tests/db/run.sh --package Sqlite         one package's cases (its folder)
#   tests/db/run.sh tinker:arith sql:basic   only these cases
#   OS=linux ARCH=arm64 RUNNER=qemu-aarch64 tests/db/run.sh
#   VERBOSE=1 tests/db/run.sh                show a diff for each failure
ulimit -c 0   # a crashing binary (esp. under qemu) must not leave core files in the repo
cd "$(dirname "$0")/../.." || exit 1
TINKER_PKGS="Core Lang Collections Database"
if [ "${1:-}" = --package ]; then
    only=${2:?usage: tests/db/run.sh --package <Folder>}; shift 2
    case " $TINKER_PKGS Sqlite " in *" $only "*) ;; *) echo "no db cases for package $only"; exit 2 ;; esac
else
    only=
fi

BIN=${BIN:-$(make -s bin-path)}
[ -x "$BIN" ] || { echo "no binary at $BIN (run make first)"; exit 1; }
case $BIN in /*) ;; *) BIN=$(pwd -P)/$BIN ;; esac
export BIN

# The oracle's environment (tests/db/oracle/run.php) — keep in sync (and
# with the packages' [test.env]).
export TEST_NOW="${TEST_NOW:-2025-01-15 10:30:00}"
export TZ=UTC
export APP_ENV=testing
export DB_CONNECTION=sqlite

# which cases: tinker:<case> here, everything else is Sqlite's
tinker= sqlite= sel=
for a in "$@"; do
    sel=1
    case $a in tinker:*) tinker="$tinker ${a#tinker:}" ;; *) sqlite="$sqlite $a" ;; esac
done
if [ -z "$sel" ]; then
    for p in $TINKER_PKGS; do
        [ -z "$only" ] || [ "$only" = "$p" ] || continue
        tinker="$tinker $(ls "$p/tests/cases" 2>/dev/null | sed -n 's/\.php$//p' | sort | tr '\n' ' ')"
    done
fi

Sqlite/tests/fixtures/build.sh || exit 1
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT INT TERM

# The expression lines of a tinker case (same rules as run.php's case_lines).
case_lines() {
    sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' \
        -e '/^$/d' -e '/^<?php/d' -e '/^\/\//d' -e '/^#/d' -e '/^--/d' "$1"
}
# The fixture a case file asks for (`// fixture: x`), default blog.
fixture_of() {
    f=$(sed -n 's#^[[:space:]]*//[[:space:]]*fixture:[[:space:]]*\([A-Za-z0-9_-]*\).*#\1#p' "$1" | head -1)
    echo "Sqlite/tests/fixtures/build/${f:-blog}.sqlite"
}
tinker_pkg() {
    for p in $TINKER_PKGS; do [ -f "$p/tests/cases/$1.php" ] && { echo "$p"; return; }; done
    echo Lang
}

rc=0
if [ -n "$(echo $tinker)" ]; then
    pass=0 fail=0 pending=0 failed=""
    for c in $tinker; do
        pkg=$(tinker_pkg "$c") src=$pkg/tests/cases/$c.php mc=tinker:$c
        [ -f "$src" ] || { echo "  no case file $src"; fail=$((fail + 1)); failed="$failed $mc"; continue; }
        db=$TMP/tinker-$c.sqlite out=$TMP/tinker-$c.txt err=$TMP/tinker-$c.err
        cp "$(fixture_of "$src")" "$db" || { fail=$((fail + 1)); failed="$failed $mc"; continue; }
        : > "$out.raw"; : > "$err"
        case_lines "$src" > "$TMP/lines"
        while IFS= read -r line; do
            DB_DATABASE=$db $RUNNER "$BIN" tinker --execute="$line" >> "$out.raw" 2>>"$err" < /dev/null \
                || printf '\n' >> "$out.raw"     # keep one output line per expression
        done < "$TMP/lines"
        # the database's path prints as <db>, also JSON-escaped (run.php does the same)
        A=$db B=$(printf '%s' "$db" | sed 's#/#\\/#g') awk '{
            n = split(ENVIRON["A"] "\n" ENVIRON["B"], pat, "\n")
            for (k = 1; k <= n; k++)
                while ((i = index($0, pat[k])) > 0)
                    $0 = substr($0, 1, i - 1) "<db>" substr($0, i + length(pat[k]))
            print }' "$out.raw" > "$out"; rm -f "$out.raw"
        if grep -q 'not implemented yet' "$err"; then
            pending=$((pending + 1))
            printf '  \033[33m…\033[0m %s (pending: %s)\n' "$mc" "$(grep -m1 'not implemented yet' "$err")"
            continue
        fi
        want=$pkg/tests/expected/tinker-$c.txt
        if [ ! -f "$want" ]; then
            printf '  \033[33m?\033[0m %s (no golden; run make golden)\n' "$mc"
            fail=$((fail + 1)); failed="$failed $mc"
        elif cmp -s "$want" "$out"; then
            pass=$((pass + 1)); printf '  \033[32m✓\033[0m %s\n' "$mc"
        else
            fail=$((fail + 1)); failed="$failed $mc"; printf '  \033[31m✗\033[0m %s\n' "$mc"
            if [ -n "$VERBOSE" ]; then
                diff "$want" "$out" | head -20 | sed 's/^/      /'
                head -5 "$err" | sed 's/^/      stderr: /'
            fi
        fi
    done
    echo
    echo "  $pass passed, $pending pending, $fail failed  (tinker cases, $BIN)"
    [ -n "$failed" ] && echo "  failed:$failed"
    [ "$fail" -eq 0 ] || rc=1
fi

# Sqlite's suites: all of them (no selection, or --package Sqlite), or the
# non-tinker cases named
if { [ -z "$sel" ] && { [ -z "$only" ] || [ "$only" = Sqlite ]; }; } || [ -n "$(echo $sqlite)" ]; then
    sh Sqlite/tests/run.sh $sqlite || rc=1
fi
exit $rc
