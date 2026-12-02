#!/bin/sh
# Run the complete account workflow on disposable NetBSD accounts.
set -eu
PATH=/usr/sbin:/usr/bin:/sbin:/bin
LC_ALL=C
export PATH LC_ALL
umask 077

usage() { printf '%s\n' 'Usage: sh examples/demo.sh' 'Run as root on NetBSD in an interactive terminal.'; }
if [ "${1-}" = -h ]; then usage; exit 0; fi
if [ "$#" -ne 0 ] || [ "$(id -u)" != 0 ] || [ "$(uname -s)" != NetBSD ]; then
    usage >&2; exit 2
fi
if ! ( : <> /dev/tty ) 2>/dev/null; then usage >&2; exit 2; fi
base=$(CDPATH= cd -P "$(dirname "$0")/.." && pwd)
cd "$base"

tag=ltd$$_
user=${tag}an other=${tag}binh
class=${tag}dev role=${tag}member next=${tag}qa
not_present() {
    if getent "$1" "$2" >/dev/null 2>&1; then return 1; else [ "$?" -eq 2 ]; fi
}
for account in "$user" "$other"; do not_present passwd "$account" || exit 2; done
for group in "$class" "$role" "$next"; do not_present group "$group" || exit 2; done

work=$(mktemp -d /var/tmp/ltht-demo.XXXXXXXXXX)
home=$(mktemp -d /home/ltht-demo.XXXXXXXXXX)
shared=$work/shared backup=$work/archive
printf 'LTHT demo on %s\nResults: %s\n\n' "$(uname -sr)" "$work"

{
    printf 'USER_DEL:%s:yes\n' "$user" "$other"
    printf 'GROUP_DEL:%s\n' "$class" "$role" "$next"
} > "$work/cleanup.conf"

cleanup() {
    sh main.sh -f "$work/cleanup.conf" > "$work/cleanup.log" 2>&1 || return 1
    for account in "$user" "$other"; do not_present passwd "$account" && [ ! -e "$home/$account" ] || return 1; done
    for group in "$class" "$role" "$next"; do not_present group "$group" || return 1; done
    if [ -d "$shared" ]; then rmdir "$shared" || return 1; fi
    rmdir "$home"
}
finish() {
    status=$?
    trap - 0 HUP INT TERM
    if cleanup; then
        printf '\nTemporary users, groups and homes removed.\n'
    else
        printf '\nCleanup failed. See %s/cleanup.log\n' "$work" >&2
        status=1
    fi
    printf 'Demo exit: %s\nReports and backups: %s\n' "$status" "$work"
    exit "$status"
}
trap finish 0
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

run() {
    report=$1; shift
    if ! "$@" > "$report" 2>&1; then tail -25 "$report" >&2; exit 1; fi
}
audit() {
    wanted=$1 report=$2; shift 2
    status=0
    sh audit.sh "$@" > "$report" || status=$?
    if [ "$status" -ne "$wanted" ]; then
        printf 'Expected audit status %s, got %s. See %s\n' "$wanted" "$status" "$report" >&2
        exit 1
    fi
}

roster=$work/roster.csv plan=$work/roster-tasks.conf perms=$work/expected-dirs.conf
printf 'username,full_name,class,role\n%s,Nguyễn Minh An,%s,%s\n%s,Trần Thanh Bình,%s,%s\n' \
    "$user" "$class" "$role" "$other" "$class" "$role" > "$roster"

printf '\n[1/4] Import CSV, preview and create accounts\n'
sh import-roster.sh -f "$roster" -b "$home" > "$plan"
printf 'DIR_PERM:%s:%s:%s:2770\n' "$shared" "$user" "$class" > "$perms"
cat "$perms" >> "$plan"
run "$work/preview.log" sh main.sh -f "$plan" -d
grep 'SUMMARY total=' "$work/preview.log"
run "$work/creation.log" sh main.sh -f "$plan"
grep 'SUMMARY total=' "$work/creation.log"
run "$work/creation-verification.log" sh tests/verify.sh -f "$plan"
grep '^Verification:' "$work/creation-verification.log"

printf '\n[2/4] Audit roster and directory permissions\n'
audit 0 "$work/audit-match.csv" -f "$roster" -p "$perms"
printf 'All declared accounts, memberships and directory permissions match.\n'

printf '\n[3/4] Change primary group, remove a role and set expiry\n'
{
    printf 'GROUP_ADD:%s:-\n' "$next"
    printf 'USER_MOD:%s:PRIMARY_GROUP:%s\n' "$user" "$next"
    printf 'USER_MOD:%s:REMOVE_GROUP:%s\n' "$user" "$role"
    printf 'USER_MOD:%s:EXPIRE:2030-06-01\n' "$user"
} > "$work/changes.conf"
run "$work/changes.log" sh main.sh -f "$work/changes.conf"
cat "$plan" "$work/changes.conf" > "$work/final-state.conf"
run "$work/changes-verification.log" sh tests/verify.sh -f "$work/final-state.conf"
grep '^Verification:' "$work/changes-verification.log"
audit 1 "$work/audit-drift.csv" -f "$roster" -p "$perms"
grep '"drift"' "$work/audit-drift.csv"

printf '\n[4/4] Verify backup and demonstrate both deletion choices\n'
mkdir "$backup"
printf '%s\n' 'LTHT demo backup marker' > "$home/$user/marker.txt"
printf 'USER_DEL:%s:yes:%s\n' "$user" "$backup" > "$work/delete.conf"
printf 'At the first prompt, type no to keep the account.\n'
run "$work/delete-decline.log" sh main.sh -f "$work/delete.conf"
getent passwd "$user" >/dev/null
test -f "$home/$user/marker.txt"
printf 'At the second prompt, type yes to delete the demo account.\n'
run "$work/delete-confirm.log" sh main.sh -f "$work/delete.conf"
not_present passwd "$user"
test ! -e "$home/$user"
set -- "$backup"/*/home.tar.gz
test "$#" -eq 2
for archive do
    gzip -t "$archive"
    test "$(tar -xOf "$archive" "$user/marker.txt")" = 'LTHT demo backup marker'
done
printf 'Both archives contain the original demo file.\n'
