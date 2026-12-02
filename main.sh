#!/bin/sh
# POSIX sh. Explicit status checks are intentional: independent tasks continue.
set -u
PATH=/usr/sbin:/usr/bin:/sbin:/bin
LC_ALL=C
export PATH LC_ALL
umask 077

usage() {
    printf '%s\n' 'Usage: sh main.sh -f INPUT [-d]' \
        '  -f FILE  Execute tasks from FILE' \
        '  -d       Plan commands without changing accounts, homes or permissions' \
        '  -h       Show this help' \
        'Root is required, including dry-run. Dry-run still writes logs and temporary files.'
}

INPUT=
DRY_RUN=0
while getopts ':f:dh' OPTION; do
    case $OPTION in
        f) INPUT=$OPTARG ;;
        d) DRY_RUN=1 ;;
        h) usage; exit 0 ;;
        *) usage >&2; exit 2 ;;
    esac
done
shift $((OPTIND - 1))
if [ -z "$INPUT" ] || [ "$#" -ne 0 ]; then usage >&2; exit 2; fi
if [ "$(id -u)" != 0 ]; then printf '%s\n' 'Root is required. Use su - first.' >&2; exit 2; fi
if [ ! -f "$INPUT" ] || [ ! -r "$INPUT" ]; then printf '%s\n' 'Input must be a readable regular file.' >&2; exit 2; fi
case $INPUT in /*) ;; *) INPUT=$PWD/$INPUT ;; esac
BASE_DIR=$(CDPATH= cd -P "$(dirname "$0")" && pwd) || exit 2
. "$BASE_DIR/lib/logger.sh"
. "$BASE_DIR/lib/common.sh"
. "$BASE_DIR/lib/parser.sh"
. "$BASE_DIR/lib/group_ops.sh"
. "$BASE_DIR/lib/user_ops.sh"
. "$BASE_DIR/lib/perm_ops.sh"
. "$BASE_DIR/lib/home_backup.sh"

OS=$(uname -s)
case $OS in NetBSD|Linux) ;; *) printf 'Unsupported OS: %s\n' "$OS" >&2; exit 2 ;; esac
LOGIN_NAME_LIMIT=$(login_name_limit "$OS")
require_commands awk sed tr getent groupadd groupdel useradd usermod userdel pgrep stat mktemp || exit 2
case $OS in NetBSD) require_commands pwhash ;; Linux) require_commands chpasswd ;; esac || exit 2

# An atomic mkdir is the lock. A check-then-touch file is racy.
LOCK_DIR=/tmp/ltht_usermgmt.lock
LOCK_HELD=0
WORK_DIR=
LOG_READY=0
TOTAL=0 SUCCEEDED=0 SKIPPED=0 FAILED=0 PLANNED=0
SHOW_SUMMARY=0
cleanup() {
    EXIT_STATUS=$?
    trap - 0 INT TERM HUP
    if [ "$SHOW_SUMMARY" = 1 ]; then summary_report; fi
    if [ -n "$WORK_DIR" ] && [ -d "$WORK_DIR" ]; then
        rm -f "$WORK_DIR/tasks.db" "$WORK_DIR/parser.err" "$WORK_DIR/groups.db" \
            "$WORK_DIR/users.db" "$WORK_DIR/homes.db" "$WORK_DIR/update.db" "$WORK_DIR/check.db" \
            "$WORK_DIR/command.out" "$WORK_DIR/secret.out"
        rmdir "$WORK_DIR" 2>/dev/null || :
    fi
    if [ "$LOCK_HELD" = 1 ]; then
        rm -f "$LOCK_DIR/pid"
        rmdir "$LOCK_DIR" 2>/dev/null || :
    fi
    exit "$EXIT_STATUS"
}
trap cleanup 0
trap 'log WARN "Interrupted by SIGINT"; exit 130' INT
trap 'log WARN "Interrupted by SIGTERM"; exit 143' TERM
trap 'log WARN "Interrupted by SIGHUP"; exit 129' HUP
if ! mkdir "$LOCK_DIR" 2>/dev/null; then
    printf 'Lock is present: %s. Inspect it; never remove an active lock.\n' "$LOCK_DIR" >&2
    exit 2
fi
LOCK_HELD=1
printf '%s\n' "$$" > "$LOCK_DIR/pid" || exit 2
WORK_DIR=$(mktemp -d /tmp/ltht_usermgmt.XXXXXXXXXX) || exit 2
init_logger || exit 2
SHOW_SUMMARY=1
log INFO "START os=$OS dry_run=$DRY_RUN" || exit 2

# Snapshot and validate every task BEFORE running the first task.
if ! parse_tasks "$INPUT" > "$WORK_DIR/tasks.db" 2> "$WORK_DIR/parser.err"; then
    while IFS= read -r MESSAGE; do log ERROR "$MESSAGE"; done < "$WORK_DIR/parser.err"
    log ERROR 'Input rejected; no management task was executed.'
    exit 2
fi
if [ "$DRY_RUN" = 1 ]; then
    getent group > "$WORK_DIR/groups.db" && getent passwd > "$WORK_DIR/users.db" || exit 2
fi

while IFS='|' read -r LINE OP A B C D E F; do
    TOTAL=$((TOTAL + 1))
    log INFO "TASK line=$LINE operation=$OP target=$A" || exit 2
    case $OP in
        GROUP_ADD) group_add "$A" "$B" ;;
        GROUP_DEL) group_del "$A" ;;
        USER_ADD) user_add "$A" "$B" "$C" "$D" "$E" "$F" ;;
        USER_PROVISION) user_add "$A" '' "$C" "$D" "$E" "$F" "$B" ;;
        USER_MOD) user_mod "$A" "$B" "$C" "$D" ;;
        USER_DEL) user_del "$A" "$B" "$C" ;;
        DIR_PERM) dir_perm "$A" "$B" "$C" "$D" ;;
    esac
    RESULT=$?
    case $RESULT in
        0)
            if [ "$DRY_RUN" = 1 ]; then
                PLANNED=$((PLANNED + 1))
                log INFO "PLANNED line=$LINE"
            else
                SUCCEEDED=$((SUCCEEDED + 1))
                log SUCCESS "Completed line=$LINE"
            fi
            ;;
        2) SKIPPED=$((SKIPPED + 1)) ;;
        *) FAILED=$((FAILED + 1)); log ERROR "Failed line=$LINE; earlier substeps may already have completed" ;;
    esac
done < "$WORK_DIR/tasks.db"
if [ "$FAILED" -ne 0 ]; then exit 1; fi
exit 0
