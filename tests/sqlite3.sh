#!/bin/sh
# Sqlite/tests/sqlite3.sh — print the path of the reference sqlite3 CLI.
#
# The database tests compare against the real sqlite3 command line tool
# (fixtures, final-state dumps, interop, crash recovery). Its build options
# change results — Android's build defaults to auto_vacuum=FULL, Fedora's to
# secure_delete=ON, and versions differ in .dump output — so every machine and
# CI use the same official sqlite.org build with SQLite's documented defaults,
# pinned below and verified by its SHA3-256.
#
#   SQ=$(tests/sqlite3.sh) || exit 1          (in the Sqlite package)
#
# Downloads once into ${XDG_CACHE_HOME:-~/.cache}/ingot/. $SQLITE3, when set,
# wins (an explicit override; the goldens assume the pinned build).
# sqlite.org publishes no linux-arm64 build: there the system sqlite3 is used,
# with a warning.

set -eu

VERSION=3.55.0
ID=3550000
YEAR=2026

if [ -n "${SQLITE3:-}" ]; then
    echo "$SQLITE3"
    exit 0
fi

os=$(uname -s) arch=$(uname -m)
case "$os-$arch" in
    Linux-x86_64)  plat=linux-x64; sum=e719dd809f30c717a08802d24005ad1d37db02815622c0500ec175342c1b52f8 ;;
    Darwin-arm64)  plat=osx-arm64; sum=0317daee1cd64cae4f4e2dd7b973ee5a1a2cb1cbdd070bfc8e14b86be36a0510 ;;
    Darwin-x86_64) plat=osx-x64;   sum=33dcccff02e5f94fdc3e716e73e065a6fc8905c584c1f5ebc07382a8dce2dbb2 ;;
    *)
        sq=$(command -v sqlite3 2>/dev/null) || { echo "sqlite3.sh: no official build for $os-$arch and no sqlite3 in PATH" >&2; exit 1; }
        echo "sqlite3.sh: warning: no official $VERSION build for $os-$arch, using $sq ($("$sq" --version | cut -d' ' -f1))" >&2
        echo "$sq"
        exit 0 ;;
esac

dir=${XDG_CACHE_HOME:-$HOME/.cache}/ingot/sqlite-tools-$plat-$ID
bin=$dir/sqlite3
if [ ! -x "$bin" ]; then
    zip=sqlite-tools-$plat-$ID.zip
    tmp=$(mktemp -d)
    trap 'rm -rf "$tmp"' EXIT
    echo "sqlite3.sh: fetching sqlite3 $VERSION ($plat) from sqlite.org" >&2
    curl -fsSL -o "$tmp/$zip" "https://sqlite.org/$YEAR/$zip"
    got=$(openssl dgst -sha3-256 -r "$tmp/$zip" 2>/dev/null | cut -d' ' -f1)
    if [ "$got" != "$sum" ]; then
        echo "sqlite3.sh: SHA3-256 mismatch for $zip (got ${got:-nothing})" >&2
        exit 1
    fi
    mkdir -p "$tmp/x"
    (cd "$tmp/x" && unzip -q "../$zip")
    found=$(find "$tmp/x" -type f -name sqlite3 | head -1)
    [ -n "$found" ] || { echo "sqlite3.sh: no sqlite3 in $zip" >&2; exit 1; }
    mkdir -p "$dir"
    cp "$found" "$bin.tmp" && chmod +x "$bin.tmp" && mv "$bin.tmp" "$bin"
fi
echo "$bin"
