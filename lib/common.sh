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

# NetBSD's LOGIN_NAME_MAX includes the terminating NUL (17 on 10.1).
login_name_limit() (
    [ "$1" = NetBSD ] || { printf '%s\n' 31; return; }
    limit=$(getconf LOGIN_NAME_MAX 2>/dev/null) || limit=17
    case $limit in ''|*[!0-9]*|???*) limit=17 ;; esac
    if [ "$limit" -lt 2 ]; then limit=17; fi
    if [ "$limit" -gt 32 ]; then limit=32; fi
    printf '%s\n' "$((limit - 1))"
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

record_has_member() {
    awk -F: -v name="$1" '
        { n=split($4, members, ","); for (i=1;i<=n;i++) if (members[i]==name) found=1 }
        END { exit !found }'
}

is_member() (
    M_USER=$(user_record "$1") || return 1
    M_GROUP=$(group_record "$2") || return 1
    M_GID=$(printf '%s\n' "$M_GROUP" | record_field 3)
    [ "$(printf '%s\n' "$M_USER" | record_field 4)" = "$M_GID" ] && return 0
    printf '%s\n' "$M_GROUP" | record_has_member "$1"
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

expiry_seconds() {
    awk -v days="$1" 'BEGIN { printf "%.0f\n", days * 86400 }'
}

expiry_matches() (
    case $OS in
        NetBSD)
            X_ACTUAL=$(awk -F: -v user="$1" '
                $1==user && NF==10 { print $7; found=1; exit }
                END { exit !found }' /etc/master.passwd) || return 1
            [ "$X_ACTUAL" = "$(expiry_seconds "$2")" ]
            ;;
        Linux)
            X_RECORD=$(getent shadow "$1" 2>/dev/null) || return 1
            X_ACTUAL=$(printf '%s\n' "$X_RECORD" | record_field 8)
            if [ "$2" = 0 ]; then [ -z "$X_ACTUAL" ]; else [ "$X_ACTUAL" = "$2" ]; fi
            ;;
    esac
)

home_exists() {
    if [ "$DRY_RUN" = 1 ] && [ -f "$WORK_DIR/homes.db" ]; then
        case $(awk -F'|' -v path="$1" '$2==path { state=$1 } END { print state }' "$WORK_DIR/homes.db") in
            present) return 0 ;;
            absent) return 1 ;;
        esac
    fi
    [ -e "$1" ]
}

dry_set_home() {
    printf '%s|%s\n' "$2" "$1" >> "$WORK_DIR/homes.db"
}

dry_update_user_field() {
    awk -F: -v OFS=: -v name="$1" -v field="$2" -v value="$3" '
        $1==name { $field=value } { print }' "$WORK_DIR/users.db" > "$WORK_DIR/update.db" &&
        mv "$WORK_DIR/update.db" "$WORK_DIR/users.db"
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

# Copy all other records and remove exact occurrences from one group only.
filter_group_member() {
    awk -F: -v OFS=: -v name="$1" -v group="$2" '
        $1==group {
            matches++
            if (NF!=4) { bad=1; next }
            n=split($4, a, ","); result=""
            for (i=1;i<=n;i++) {
                if (a[i]==name) removed=1
                else if (a[i]!="") result=result (result=="" ? "" : ",") a[i]
            }
            $4=result
        }
        { print }
        END { exit (matches!=1 || bad || !removed) }'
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
