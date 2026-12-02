#!/bin/sh
dir_perm() (
    P_USER=$(user_record "$2" 2>/dev/null) || { log ERROR "Missing owner $2"; return 1; }
    P_GROUP=$(group_record "$3" 2>/dev/null) || { log ERROR "Missing group $3"; return 1; }
    safe_path "$1" || return 1
    P_UID=$(printf '%s\n' "$P_USER" | record_field 3)
    P_GID=$(printf '%s\n' "$P_GROUP" | record_field 3)
    if [ -d "$1" ] && [ "$(directory_state "$1")" = "$P_UID|$P_GID|$4" ]; then
        log WARN "Directory $1 already matches; skipped"
        return 2
    fi
    run_command mkdir -p "$1" || return 1
    run_command chown "$2:$3" "$1" || return 1
    # chown can clear special bits; always chmod AFTER chown.
    run_command chmod "$4" "$1" || return 1
)
