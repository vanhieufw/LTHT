#!/bin/sh
# Shared runtime checks and a private account model used only by dry-run.
require_commands() (
    for R_COMMAND do
        command -v "$R_COMMAND" >/dev/null 2>&1 || {
            printf 'Missing command: %s\n' "$R_COMMAND" >&2
            return 1
        }
    done
)

group_record() {
    if [ "$DRY_RUN" = 1 ]; then
        awk -F: -v key="$1" '$1 == key { print; found=1; exit } END { if (!found) exit 1 }' "$WORK_DIR/groups.db"
    else
        getent group "$1"
    fi
}

user_record() {
    if [ "$DRY_RUN" = 1 ]; then
        awk -F: -v key="$1" '$1 == key { print; found=1; exit } END { if (!found) exit 1 }' "$WORK_DIR/users.db"
    else
        getent passwd "$1"
    fi
}

all_groups() {
    if [ "$DRY_RUN" = 1 ]; then cat "$WORK_DIR/groups.db"; else getent group; fi
}

all_users() {
    if [ "$DRY_RUN" = 1 ]; then cat "$WORK_DIR/users.db"; else getent passwd; fi
}

record_field() {
    awk -F: -v field="$1" 'NR == 1 { print $field }'
}

is_member() (
    M_USER=$(user_record "$1") || return 1
    M_GROUP=$(group_record "$2") || return 1
    M_GID=$(printf '%s\n' "$M_GROUP" | record_field 3)
    [ "$(printf '%s\n' "$M_USER" | record_field 4)" = "$M_GID" ] && return 0
    printf '%s\n' "$M_GROUP" | awk -F: -v name="$1" '
        { n=split($4, members, ","); for (i=1;i<=n;i++) if (members[i]==name) found=1 }
        END { exit !found }'
)

# Reject symlinks in every existing path component, including dangling links.
# This is a precheck, not an atomic defence against hostile filesystem writers.
safe_path() (
    P_REST=${1#/}
    P_CURRENT=
    while [ -n "$P_REST" ]; do
        P_PART=${P_REST%%/*}
        P_CURRENT=$P_CURRENT/$P_PART
        if [ -L "$P_CURRENT" ]; then
            log ERROR "Symbolic-link path component: $P_CURRENT"
            return 1
        fi
        if [ -e "$P_CURRENT" ] && [ ! -d "$P_CURRENT" ]; then
            log ERROR "Non-directory path component: $P_CURRENT"
            return 1
        fi
        case $P_REST in */*) P_REST=${P_REST#*/} ;; *) break ;; esac
    done
)

valid_shell() {
    if [ ! -f "$1" ] || [ ! -x "$1" ]; then
        log ERROR "Shell is not an executable regular file: $1"
        return 1
    fi
    if ! awk -v shell="$1" '$0 == shell { found=1 } END { exit !found }' /etc/shells; then
        log ERROR "Shell is not listed in /etc/shells: $1"
        return 1
    fi
}

directory_state() {
    case $OS in
        # L excludes suid/sgid/sticky on NetBSD. Read the complete octal mode.
        NetBSD) stat -f '%u|%g|%Op' "$1" ;;
        Linux) stat -c '%u|%g|%a' "$1" ;;
    esac | awk -F'|' 'NF==3 {
        mode=$3
        # Strip octal file-type digits while retaining all four permission digits.
        if (length(mode)>4) mode=substr(mode,length(mode)-3)
        printf "%s|%s|%04d\n", $1, $2, mode+0
    }'
}

dry_add_member() {
    awk -F: -v OFS=: -v name="$1" -v group="$2" '
        $1==group {
            n=split($4, a, ","); found=0
            for (i=1;i<=n;i++) if (a[i]==name) found=1
            if (!found) $4=$4 ($4=="" ? "" : ",") name
        } { print }' "$WORK_DIR/groups.db" > "$WORK_DIR/update.db" &&
        mv "$WORK_DIR/update.db" "$WORK_DIR/groups.db"
}

dry_remove_user() {
    awk -F: -v name="$1" '$1!=name' "$WORK_DIR/users.db" > "$WORK_DIR/update.db" &&
        mv "$WORK_DIR/update.db" "$WORK_DIR/users.db" || return 1
    awk -F: -v OFS=: -v name="$1" '{
        n=split($4, a, ","); result=""
        for (i=1;i<=n;i++) if (a[i]!="" && a[i]!=name) result=result (result=="" ? "" : ",") a[i]
        $4=result; print
    }' "$WORK_DIR/groups.db" > "$WORK_DIR/update.db" &&
        mv "$WORK_DIR/update.db" "$WORK_DIR/groups.db"
}
