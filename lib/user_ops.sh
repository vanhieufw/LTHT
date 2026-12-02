#!/bin/sh
netbsd_hash() {
    # Password goes over stdin; never put plaintext in pwhash argv.
    printf '%s\n' "$1" | pwhash -b 12 2>/dev/null
}

set_password() (
    if [ "$DRY_RUN" = 1 ]; then
        case $OS in
            NetBSD) log INFO "PLAN: pwhash (stdin) -> usermod -p <redacted> $1" ;;
            Linux) log INFO "PLAN: chpasswd (stdin for $1; password redacted)" ;;
        esac
        return $?
    fi
    case $OS in
        NetBSD)
            U_HASH=$(netbsd_hash "$2") || return 1
            [ -n "$U_HASH" ] || { log ERROR 'pwhash returned an empty hash'; return 1; }
            run_private "usermod -p <redacted> $1" usermod -p "$U_HASH" "$1"
            ;;
        Linux)
            log INFO "RUN: chpasswd (stdin for $1; password redacted)" || return 1
            if printf '%s:%s\n' "$1" "$2" | chpasswd > "$WORK_DIR/secret.out" 2>&1; then
                : > "$WORK_DIR/secret.out"
                return 0
            fi
            : > "$WORK_DIR/secret.out"
            log ERROR "chpasswd failed for $1; account may remain locked"
            return 1
            ;;
    esac
)

user_add() (
    # Arguments: username password primary secondary home shell [full name].
    U_FULL_NAME=${7-}
    if user_record "$1" >/dev/null 2>&1; then
        log WARN "User $1 already exists; credentials and attributes were not changed"
        return 2
    fi
    G_RECORD=$(group_record "$3" 2>/dev/null) || {
        log ERROR "Missing primary group $3"; return 1;
    }
    U_GID=$(printf '%s\n' "$G_RECORD" | record_field 3)
    if [ -n "$U_FULL_NAME" ] && ! provision_group "$3" "$U_GID"; then return 1; fi
    U_GROUPS=$(printf '%s' "$4" | tr ',' ' ')
    for U_GROUP in $U_GROUPS; do
        G_RECORD=$(group_record "$U_GROUP" 2>/dev/null) || {
            log ERROR "Missing secondary group $U_GROUP"; return 1;
        }
        if [ -n "$U_FULL_NAME" ] && ! provision_group "$U_GROUP" "$(printf '%s\n' "$G_RECORD" | record_field 3)"; then
            return 1
        fi
    done
    valid_shell "$6" && safe_path "$5" || return 1
    # Do not let useradd silently reuse a pre-existing directory.
    if home_exists "$5"; then
        log ERROR "Home already exists for a new account: $5"
        return 1
    fi
    U_NAME=$1 U_PASSWORD=$2 U_PRIMARY=$3 U_SECONDARY=$4 U_HOME=$5 U_SHELL=$6
    U_HASH='!'
    if [ "$OS" = NetBSD ]; then
        U_HASH='*************'
        if [ "$DRY_RUN" = 0 ] && [ -n "$U_PASSWORD" ]; then
            U_HASH=$(netbsd_hash "$U_PASSWORD") || return 1
            [ -n "$U_HASH" ] || { log ERROR 'pwhash returned an empty hash'; return 1; }
        fi
    fi
    set -- useradd -m -g "$U_PRIMARY" -d "$U_HOME" -s "$U_SHELL" -p "$U_HASH"
    if [ -n "$U_SECONDARY" ]; then set -- "$@" -G "$U_SECONDARY"; fi
    if [ -n "$U_FULL_NAME" ]; then set -- "$@" -c "$U_FULL_NAME"; fi
    set -- "$@" "$U_NAME"
    run_private "useradd -m -g $U_PRIMARY -d '$U_HOME' -s $U_SHELL -G '$U_SECONDARY' -p <redacted> $U_NAME" "$@" || return 1
    if [ "$DRY_RUN" = 1 ]; then
        printf '%s:*:planned_%s:%s:%s:%s:%s\n' \
            "$U_NAME" "$U_NAME" "$U_GID" "$U_FULL_NAME" "$U_HOME" "$U_SHELL" >> "$WORK_DIR/users.db" || return 1
        dry_set_home "$U_HOME" present || return 1
        for U_GROUP in $U_GROUPS; do dry_add_member "$U_NAME" "$U_GROUP" || return 1; done
    elif [ "$OS" = Linux ] && [ -n "$U_PASSWORD" ]; then
        set_password "$U_NAME" "$U_PASSWORD" || {
            log ERROR "Partial operation: $U_NAME was created, but password setup failed"
            return 1
        }
    fi
)

provision_group() {
    case $1:$2 in
        root:*|wheel:*|sudo:*|*:0) log ERROR "Roster provisioning disallows privileged group $1"; return 1 ;;
    esac
}

user_mod() (
    U_RECORD=$(user_record "$1" 2>/dev/null) || {
        log ERROR "Cannot modify absent user $1"; return 1;
    }
    if [ "$(printf '%s\n' "$U_RECORD" | record_field 3)" = 0 ]; then
        log ERROR 'Refusing to modify UID 0'
        return 1
    fi
    case $2 in
        LOCK|UNLOCK)
            case $OS:$2 in
                NetBSD:LOCK) run_command usermod -C yes "$1" ;;
                NetBSD:UNLOCK) run_command usermod -C no "$1" ;;
                Linux:LOCK) run_command usermod -L "$1" ;;
                Linux:UNLOCK) run_command usermod -U "$1" ;;
            esac || return 1
            ;;
        SHELL)
            valid_shell "$3" || return 1
            if [ "$(printf '%s\n' "$U_RECORD" | record_field 7)" = "$3" ]; then
                log WARN "Shell for $1 already matches; skipped"
                return 2
            fi
            run_command usermod -s "$3" "$1" || return 1
            if [ "$DRY_RUN" = 1 ]; then dry_update_user_field "$1" 7 "$3" || return 1; fi
            ;;
        ADD_GROUP)
            group_record "$3" >/dev/null 2>&1 || { log ERROR "Missing group $3"; return 1; }
            if is_member "$1" "$3"; then
                log WARN "User $1 already belongs to $3; skipped"
                return 2
            fi
            case $OS in
                NetBSD) run_command usermod -G "$3" "$1" ;;
                Linux) run_command usermod -a -G "$3" "$1" ;;
            esac || return 1
            if [ "$DRY_RUN" = 1 ]; then dry_add_member "$1" "$3" || return 1; fi
            ;;
        PRIMARY_GROUP)
            G_RECORD=$(group_record "$3" 2>/dev/null) || { log ERROR "Missing group $3"; return 1; }
            G_GID=$(printf '%s\n' "$G_RECORD" | record_field 3)
            if [ "$(printf '%s\n' "$U_RECORD" | record_field 4)" = "$G_GID" ]; then
                log WARN "Primary group for $1 already matches; skipped"
                return 2
            fi
            run_command usermod -g "$3" "$1" || return 1
            if [ "$DRY_RUN" = 1 ]; then dry_update_user_field "$1" 4 "$G_GID" || return 1; fi
            ;;
        REMOVE_GROUP)
            G_RECORD=$(group_record "$3" 2>/dev/null) || { log ERROR "Missing group $3"; return 1; }
            if [ "$(printf '%s\n' "$G_RECORD" | record_field 3)" = "$(printf '%s\n' "$U_RECORD" | record_field 4)" ]; then
                log ERROR "$3 is primary for $1; change PRIMARY_GROUP first"
                return 1
            fi
            if ! printf '%s\n' "$G_RECORD" | record_has_member "$1"; then
                log WARN "$1 has no supplementary membership in $3; skipped"
                return 2
            fi
            if [ "$DRY_RUN" = 1 ]; then
                log INFO "PLAN: remove supplementary member $1 from $3" || return 1
                filter_group_member "$1" "$3" < "$WORK_DIR/groups.db" > "$WORK_DIR/update.db" &&
                    mv "$WORK_DIR/update.db" "$WORK_DIR/groups.db" || return 1
            else
                case $OS in
                    NetBSD)
                        require_commands flock || return 1
                        netbsd_remove_member "$1" "$3" || return 1
                        ;;
                    Linux)
                        require_commands gpasswd && run_command gpasswd -d "$1" "$3" || return 1
                        ;;
                esac
            fi
            ;;
        EXPIRE)
            if [ "$DRY_RUN" = 0 ] && expiry_matches "$1" "$4"; then
                log WARN "Expiration for $1 already matches; skipped"
                return 2
            fi
            U_EXPIRY=$3
            case $OS in
                NetBSD) U_EXPIRY=$(expiry_seconds "$4") || return 1 ;;
                Linux) if [ "$4" = 0 ]; then U_EXPIRY=; fi ;;
            esac
            run_command usermod -e "$U_EXPIRY" "$1" || return 1
            if [ "$DRY_RUN" = 0 ] && ! expiry_matches "$1" "$4"; then
                log ERROR "Account expiration for $1 differs from the requested date $3"
                return 1
            fi
            ;;
        PASSWORD) set_password "$1" "$3" || return 1 ;;
        *) log ERROR 'Unsupported user modification'; return 1 ;;
    esac
)

user_is_idle() (
    # Check both effective and real UID. Treat pgrep errors as unsafe.
    case $2 in planned_*) return 0 ;; esac
    for U_FLAG in -u -U; do
        pgrep "$U_FLAG" "$2" '.*' > /dev/null 2>&1
        U_RC=$?
        if [ "$U_RC" = 0 ]; then log ERROR "User $1 has running processes"; return 1; fi
        if [ "$U_RC" != 1 ]; then log ERROR "pgrep failed for $1 (status $U_RC)"; return 1; fi
    done
)

home_is_exclusive() (
    all_users > "$WORK_DIR/check.db" || return 1
    awk -F: -v name="$1" -v home="$2" '
        $1!=name && (index($6,home "/")==1 || index(home,$6 "/")==1 || $6==home) { overlap=1 }
        END { exit overlap }' "$WORK_DIR/check.db" || return 1
    [ -n "$3" ] || return 0
    while IFS=: read -r H_USER H_PASSWORD H_UID H_GID H_GECOS H_HOME H_SHELL; do
        [ "$H_USER" != "$1" ] && [ -n "$H_HOME" ] && [ -d "$H_HOME" ] || continue
        H_REAL=$(CDPATH= cd -P "$H_HOME" 2>/dev/null && pwd -P) || return 1
        case $H_REAL in "$2"|"$2"/*) return 1 ;; esac
        case $2 in "$H_REAL"/*) return 1 ;; esac
    done < "$WORK_DIR/check.db"
)

user_del() (
    U_RECORD=$(user_record "$1" 2>/dev/null)
    if [ -z "$U_RECORD" ]; then log WARN "User $1 is absent; skipped"; return 2; fi
    U_UID=$(printf '%s\n' "$U_RECORD" | record_field 3)
    U_HOME=$(printf '%s\n' "$U_RECORD" | record_field 6)
    [ "$U_UID" != 0 ] || { log ERROR 'Refusing to delete UID 0'; return 1; }
    U_NAME=$1
    U_REMOVE=$2
    U_BACKUP=${3-}
    user_is_idle "$U_NAME" "$U_UID" || return 1
    set -- userdel
    # Override NetBSD preserve=yes, which otherwise leaves the account in place.
    if [ "$OS" = NetBSD ]; then set -- "$@" -p no; fi
    if [ "$U_REMOVE" = yes ]; then
        # NetBSD userdel internally invokes shell commands with the home path.
        # Validate even homes read from an existing system account, not our input.
        case $U_HOME in
            *[!A-Za-z0-9_./-]*) log ERROR 'Home contains unsupported characters'; return 1 ;;
        esac
        case $U_HOME in
            /home/*|/usr/home/*) ;;
            *) log ERROR "Home deletion is restricted to /home/* or /usr/home/*: $U_HOME"; return 1 ;;
        esac
        case $U_HOME in */../*|*/./*|*/..|*/.|*//*|*/) log ERROR 'Unsafe home path'; return 1 ;; esac
        safe_path "$U_HOME" || return 1
        if ! home_is_exclusive "$U_NAME" "$U_HOME" "$U_BACKUP"; then
            log ERROR 'Could not establish that the home is unique to this account'; return 1
        fi
        if [ -n "$U_BACKUP" ]; then
            backup_home "$U_NAME" "$U_HOME" "$U_BACKUP" || return $?
            if [ "$DRY_RUN" = 0 ]; then
                if [ "$(user_record "$U_NAME" 2>/dev/null)" != "$U_RECORD" ]; then
                    log ERROR 'Account changed during backup confirmation'; return 1
                fi
                user_is_idle "$U_NAME" "$U_UID" && home_is_exclusive "$U_NAME" "$U_HOME" "$U_BACKUP" || return 1
            fi
        fi
        set -- "$@" -r
    fi
    run_command "$@" "$U_NAME" || return 1
    if [ "$DRY_RUN" = 1 ]; then
        dry_remove_user "$U_NAME" || return 1
        if [ "$U_REMOVE" = yes ]; then dry_set_home "$U_HOME" absent || return 1; fi
    elif [ -n "$U_BACKUP" ] && { user_record "$U_NAME" >/dev/null 2>&1 || [ -e "$U_HOME" ] || [ -L "$U_HOME" ]; }; then
        log ERROR 'Deletion is incomplete; the backup has been kept'
        return 1
    fi
)
