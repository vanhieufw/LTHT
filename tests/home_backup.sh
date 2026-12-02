#!/bin/sh
# Exercise the backup guard without changing any system account.
set -eu
umask 077

OS=$(uname -s)
case $OS in
    Linux|NetBSD) ;;
    *) printf 'Unsupported test OS: %s\n' "$OS" >&2; exit 2 ;;
esac
if [ "$(id -u)" -ne 0 ]; then
    printf 'Run as root to test the destination ownership checks.\n' >&2
    exit 2
fi

BASE_DIR=$(CDPATH= cd -P "$(dirname "$0")/.." && pwd)
WORK_DIR=$(mktemp -d "${TMPDIR:-/tmp}/ltht_backup_test.XXXXXXXXXX")
trap 'rm -rf "$WORK_DIR"' 0
trap 'exit 1' HUP INT TERM

log() { printf '%s\n' "$*"; }
fail() { printf 'FAIL %s\n' "$*" >&2; exit 1; }
expect_status() {
    expected=$1
    shift
    actual=0
    "$@" > "$WORK_DIR/result" || actual=$?
    [ "$actual" -eq "$expected" ] || {
        cat "$WORK_DIR/result" >&2
        fail "Expected status $expected, got $actual for $*"
    }
}

. "$BASE_DIR/lib/common.sh"
. "$BASE_DIR/lib/home_backup.sh"

home=$WORK_DIR/home
destination=$WORK_DIR/backup
mkdir "$home" "$home/nested" "$destination" "$WORK_DIR/unsafe"
printf 'backup contents\n' > "$home/file"
chmod 0777 "$WORK_DIR/unsafe"
ln -s "$WORK_DIR" "$WORK_DIR/link"

DRY_RUN=1
expect_status 0 backup_home sample "$home" "$destination"
expect_status 1 backup_home sample "$home" "$home/nested"
expect_status 1 backup_home sample "$home" "$WORK_DIR/./backup"
expect_status 1 backup_home sample "$home" "$WORK_DIR/link/backup"
expect_status 1 backup_home sample "$home" "$WORK_DIR/unsafe"
expect_status 1 backup_home sample "$home" "$WORK_DIR/missing"

DRY_RUN=0
if ! ( : <> /dev/tty ) 2>/dev/null; then
    printf 'yes\n' | expect_status 1 backup_home sample "$home" "$destination"
else
    printf 'SKIP stdin check (a controlling terminal is present)\n'
fi
[ -z "$(ls -A "$destination")" ] || fail 'An archive was created during dry-run or with no controlling terminal'
[ -f "$home/file" ] || fail 'The original home changed'
printf 'PASS home backup guards\n'
