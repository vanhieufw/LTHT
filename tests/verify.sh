#!/bin/sh
# Read-only account/filesystem verification. Private temp files and a lock remain necessary.
set -u
PATH=/usr/sbin:/usr/bin:/sbin:/bin
LC_ALL=C
export PATH LC_ALL
umask 077

usage() { printf '%s\n' 'Usage: sh tests/verify.sh -f INPUT'; }
INPUT=
while getopts ':f:h' OPTION; do
    case $OPTION in f) INPUT=$OPTARG ;; h) usage; exit 0 ;; *) usage >&2; exit 2 ;; esac
done
shift $((OPTIND - 1))
if [ -z "$INPUT" ] || [ "$#" -ne 0 ]; then usage >&2; exit 2; fi
if [ "$(id -u)" != 0 ]; then printf '%s\n' 'Run verification as root to inspect lock state.' >&2; exit 2; fi
if [ ! -f "$INPUT" ] || [ ! -r "$INPUT" ]; then printf '%s\n' 'Unreadable input file.' >&2; exit 2; fi
case $INPUT in /*) ;; *) INPUT=$PWD/$INPUT ;; esac
BASE_DIR=$(CDPATH= cd -P "$(dirname "$0")/.." && pwd) || exit 2
. "$BASE_DIR/lib/common.sh"
. "$BASE_DIR/lib/parser.sh"
OS=$(uname -s)
case $OS in NetBSD|Linux) ;; *) printf 'Unsupported OS: %s\n' "$OS" >&2; exit 2 ;; esac
require_commands awk getent id stat mktemp sort || exit 2
DRY_RUN=0
WORK_DIR=
LOCK_DIR=/tmp/ltht_usermgmt.lock
LOCK_HELD=0
cleanup() {
    V_EXIT=$?
    trap - 0 INT TERM HUP
    if [ -n "$WORK_DIR" ] && [ -d "$WORK_DIR" ]; then
        rm -f "$WORK_DIR/tasks.db" "$WORK_DIR/expected.db" "$WORK_DIR/sorted.db"
        rmdir "$WORK_DIR" 2>/dev/null || :
    fi
    if [ "$LOCK_HELD" = 1 ]; then rm -f "$LOCK_DIR/pid"; rmdir "$LOCK_DIR" 2>/dev/null || :; fi
    exit "$V_EXIT"
}
trap cleanup 0
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'exit 129' HUP
if ! mkdir "$LOCK_DIR" 2>/dev/null; then printf '%s\n' 'Management/verification lock is present.' >&2; exit 2; fi
LOCK_HELD=1
printf '%s\n' "$$" > "$LOCK_DIR/pid" || exit 2
WORK_DIR=$(mktemp -d /tmp/ltht_verify.XXXXXXXXXX) || exit 2
parse_tasks "$INPUT" > "$WORK_DIR/tasks.db" || exit 2

# Fold the operation stream into FINAL expectations. Do not test a deleted
# account as if it should still satisfy its earlier USER_ADD / USER_MOD lines.
awk -F'|' '
function add_group(name, group) {
    if (index("," extras[name] ",", "," group ",")==0)
        extras[name]=extras[name] (extras[name]=="" ? "" : ",") group
    delete removed[name,group]
}
function remove_group(name, group,    parts, n, i) {
    n=split(extras[name],parts,","); extras[name]=""
    for (i=1;i<=n;i++)
        if (parts[i]!="" && parts[i]!=group)
            extras[name]=extras[name] (extras[name]=="" ? "" : ",") parts[i]
    removed[name,group]=1
}
$2=="GROUP_ADD" { if (!gp[$3] || $4!="") gid[$3]=$4; gp[$3]=1 }
$2=="GROUP_DEL" { gp[$3]=0; gid[$3]="" }
$2=="USER_ADD" || $2=="USER_PROVISION" {
    up[$3]=1; primary[$3]=$5; extras[$3]=$6; home[$3]=$7; shell[$3]=$8
    lock[$3]=""; password[$3]=1
    if ($2=="USER_PROVISION") {
        display[$3]=$4; password_disabled[$3]=1; delete password[$3]
    } else {
        delete display[$3]; delete password_disabled[$3]
    }
    delete oldhome[$3]; delete removal[$3]; delete expires[$3]
    for (key in removed) { split(key,pair,SUBSEP); if (pair[1]==$3) delete removed[key] }
}
$2=="USER_MOD" {
    up[$3]=1
    if ($4=="LOCK") lock[$3]="locked"
    if ($4=="UNLOCK") lock[$3]="unlocked"
    if ($4=="SHELL") shell[$3]=$5
    if ($4=="ADD_GROUP" && $5!=primary[$3]) add_group($3,$5)
    if ($4=="REMOVE_GROUP") remove_group($3,$5)
    if ($4=="PRIMARY_GROUP") primary[$3]=$5
    if ($4=="EXPIRE") expires[$3]=$5 "|" $6
    if ($4=="PASSWORD") { password[$3]=1; lock[$3]=""; delete password_disabled[$3] }
}
$2=="USER_DEL" { up[$3]=0; oldhome[$3]=home[$3]; removal[$3]=$4 }
$2=="DIR_PERM" { directory[$3]=$4 "|" $5 "|" $6 }
END {
    for (g in gp) print "GROUP|" g "|" gp[g] "|" gid[g]
    for (u in up) {
        print "USER|" u "|" up[u] "|" primary[u] "|" home[u] "|" shell[u] "|" lock[u] "|" extras[u]
        if (up[u] && password[u]) print "PASSWORD|" u
        if (up[u] && password_disabled[u]) print "PASSWORD_DISABLED|" u
        if (up[u] && (u in display)) print "NAME|" u "|" display[u]
        if (up[u] && (u in expires)) print "EXPIRES|" u "|" expires[u]
        if (!up[u] && (u in removal)) print "HOME|" u "|" oldhome[u] "|" removal[u]
    }
    for (key in removed) {
        split(key,pair,SUBSEP)
        if (up[pair[1]]) print "NONMEMBER|" pair[1] "|" pair[2]
    }
    for (d in directory) print "DIR|" d "|" directory[d]
}' "$WORK_DIR/tasks.db" > "$WORK_DIR/expected.db" || exit 2
sort "$WORK_DIR/expected.db" > "$WORK_DIR/sorted.db" || exit 2

PASS=0 FAIL=0 SKIP=0
pass() { PASS=$((PASS + 1)); printf 'PASS %s\n' "$*"; }
fail() { FAIL=$((FAIL + 1)); printf 'FAIL %s\n' "$*"; }
skip() { SKIP=$((SKIP + 1)); printf 'SKIP %s\n' "$*"; }
check() {
    V_LABEL=$1
    shift
    if "$@"; then pass "$V_LABEL"; else fail "$V_LABEL"; fi
}

password_field() {
    case $OS in
        NetBSD) awk -F: -v name="$1" '$1==name { print $2; exit }' /etc/master.passwd ;;
        Linux) getent shadow "$1" 2>/dev/null | record_field 2 ;;
    esac
}

password_is_disabled() (
    V_HASH=$(password_field "$1") || return 1
    case $OS in
        NetBSD) [ "${V_HASH#\*LOCKED\*}" = '*************' ] ;;
        Linux) case $V_HASH in '!'|'!!'|'*') return 0 ;; *) return 1 ;; esac ;;
    esac
)

while IFS='|' read -r KIND TARGET A B C D E F; do
    case $KIND in
        GROUP)
            V_RECORD=$(getent group "$TARGET" 2>/dev/null)
            if [ "$A" = 0 ]; then
                check "group $TARGET absent" test -z "$V_RECORD"
            elif [ -z "$V_RECORD" ]; then
                fail "group $TARGET missing"
            else
                pass "group $TARGET exists"
                printf '     %s\n' "$V_RECORD"
                if [ -n "$B" ]; then
                    check "group $TARGET GID=$B" test "$(printf '%s\n' "$V_RECORD" | record_field 3)" = "$B"
                fi
            fi
            ;;
        USER)
            V_RECORD=$(getent passwd "$TARGET" 2>/dev/null)
            if [ "$A" = 0 ]; then
                check "user $TARGET absent" test -z "$V_RECORD"
                continue
            fi
            if [ -z "$V_RECORD" ]; then fail "user $TARGET missing"; continue; fi
            check "id $TARGET" id "$TARGET"
            if [ -n "$B" ]; then
                V_GROUP=$(getent group "$B" 2>/dev/null)
                V_GID=$(printf '%s\n' "$V_GROUP" | record_field 3)
                check "user $TARGET primary=$B" test "$(printf '%s\n' "$V_RECORD" | record_field 4)" = "$V_GID"
            fi
            if [ -n "$C" ]; then
                check "user $TARGET home field=$C" test "$(printf '%s\n' "$V_RECORD" | record_field 6)" = "$C"
                check "user $TARGET home directory exists" test -d "$C"
            fi
            if [ -n "$D" ]; then
                check "user $TARGET shell=$D" test "$(printf '%s\n' "$V_RECORD" | record_field 7)" = "$D"
            fi
            for V_GROUP in $(printf '%s' "$F" | tr ',' ' '); do
                check "user $TARGET member of $V_GROUP" is_member "$TARGET" "$V_GROUP"
            done
            if [ -n "$E" ]; then
                V_HASH=$(password_field "$TARGET")
                if [ -z "$V_HASH" ]; then
                    fail "user $TARGET password/lock field unavailable"
                    continue
                fi
                V_LOCKED=no
                case $OS:$V_HASH in NetBSD:\*LOCKED\**|Linux:!*) V_LOCKED=yes ;; esac
                if [ "$E" = locked ]; then
                    check "user $TARGET password is locked" test "$V_LOCKED" = yes
                else
                    check "user $TARGET password lock removed" test "$V_LOCKED" = no
                fi
                unset V_HASH
            fi
            ;;
        NAME)
            V_RECORD=$(user_record "$TARGET" 2>/dev/null)
            check "user $TARGET full name" test "$(printf '%s\n' "$V_RECORD" | record_field 5)" = "$A"
            ;;
        EXPIRES)
            check "user $TARGET expiration=$A" expiry_matches "$TARGET" "$B"
            ;;
        NONMEMBER)
            V_GROUP=$(group_record "$A" 2>/dev/null)
            if printf '%s\n' "$V_GROUP" | record_has_member "$TARGET"; then
                fail "user $TARGET still a supplementary member of $A"
            else
                pass "user $TARGET not a supplementary member of $A"
            fi
            ;;
        HOME)
            if [ -z "$A" ]; then
                skip "home policy for $TARGET: path was not specified by a USER_ADD in this input"
            elif [ "$B" = yes ]; then
                if [ ! -e "$A" ] && [ ! -L "$A" ]; then pass "home $A removed"; else fail "home $A still exists"; fi
            else
                check "home $A retained" test -d "$A"
            fi
            ;;
        DIR)
            if [ ! -d "$TARGET" ] || [ -L "$TARGET" ]; then fail "directory $TARGET missing or symlink"; continue; fi
            ls -ld "$TARGET"
            V_UID=$(id -u "$A" 2>/dev/null)
            V_GROUP=$(getent group "$B" 2>/dev/null)
            V_GID=$(printf '%s\n' "$V_GROUP" | record_field 3)
            if [ -z "$V_UID" ] || [ -z "$V_GID" ]; then fail "directory $TARGET owner/group unavailable"; continue; fi
            check "directory $TARGET owner=$A group=$B mode=$C" test "$(directory_state "$TARGET")" = "$V_UID|$V_GID|$C"
            ;;
        PASSWORD)
            skip "password for $TARGET: this verifier does not authenticate or compare plaintext secrets"
            ;;
        PASSWORD_DISABLED)
            check "user $TARGET has no usable password hash" password_is_disabled "$TARGET"
            ;;
    esac
done < "$WORK_DIR/sorted.db"
printf '\nVerification: PASS=%s FAIL=%s SKIP=%s\n' "$PASS" "$FAIL" "$SKIP"
if [ "$FAIL" -ne 0 ]; then exit 1; fi
exit 0
