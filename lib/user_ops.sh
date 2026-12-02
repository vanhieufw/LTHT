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
    # Arguments: username password primary secondary home shell.
    if user_record "$1" >/dev/null 2>&1; then
        log WARN "User $1 already exists; credentials and attributes were not changed"
        return 2
    fi
    G_RECORD=$(group_record "$3" 2>/dev/null) || {
        log ERROR "Missing primary group $3"; return 1;
    }
    U_GID=$(printf '%s\n' "$G_RECORD" | record_field 3)
    U_GROUPS=$(printf '%s' "$4" | tr ',' ' ')
    for U_GROUP in $U_GROUPS; do
        group_record "$U_GROUP" >/dev/null 2>&1 || {
            log ERROR "Missing secondary group $U_GROUP"; return 1;
        }
    done
    valid_shell "$6" && safe_path "$5" || return 1
    # Do not let useradd silently reuse a pre-existing directory.
    if [ -e "$5" ]; then
        log ERROR "Home already exists for a new account: $5"
        return 1
    fi
    U_NAME=$1 U_PASSWORD=$2 U_PRIMARY=$3 U_SECONDARY=$4 U_HOME=$5 U_SHELL=$6
    U_HASH='!'
    if [ "$OS" = NetBSD ] && [ "$DRY_RUN" = 0 ]; then
        U_HASH=$(netbsd_hash "$U_PASSWORD") || return 1
        [ -n "$U_HASH" ] || { log ERROR 'pwhash returned an empty hash'; return 1; }
    fi
    set -- useradd -m -g "$U_PRIMARY" -d "$U_HOME" -s "$U_SHELL" -p "$U_HASH"
    if [ -n "$U_SECONDARY" ]; then set -- "$@" -G "$U_SECONDARY"; fi
    set -- "$@" "$U_NAME"
    run_private "useradd -m -g $U_PRIMARY -d '$U_HOME' -s $U_SHELL -G '$U_SECONDARY' -p <redacted> $U_NAME" "$@" || return 1
    if [ "$DRY_RUN" = 1 ]; then
        printf '%s:*:planned_%s:%s::%s:%s\n' "$U_NAME" "$U_NAME" "$U_GID" "$U_HOME" "$U_SHELL" >> "$WORK_DIR/users.db" || return 1
        for U_GROUP in $U_GROUPS; do dry_add_member "$U_NAME" "$U_GROUP" || return 1; done
    elif [ "$OS" = Linux ]; then
        set_password "$U_NAME" "$U_PASSWORD" || {
            log ERROR "Partial operation: $U_NAME was created, but password setup failed"
            return 1
        }
    fi
)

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
            if [ "$DRY_RUN" = 1 ]; then
                awk -F: -v OFS=: -v name="$1" -v shell="$3" '
                    $1==name { $7=shell } { print }' "$WORK_DIR/users.db" > "$WORK_DIR/update.db" &&
                    mv "$WORK_DIR/update.db" "$WORK_DIR/users.db" || return 1
            fi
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
        PASSWORD) set_password "$1" "$3" || return 1 ;;
        *) log ERROR 'Unsupported user modification'; return 1 ;;
    esac
)

user_del() (
    U_RECORD=$(user_record "$1" 2>/dev/null)
    if [ -z "$U_RECORD" ]; then log WARN "User $1 is absent; skipped"; return 2; fi
    U_UID=$(printf '%s\n' "$U_RECORD" | record_field 3)
    U_HOME=$(printf '%s\n' "$U_RECORD" | record_field 6)
    [ "$U_UID" != 0 ] || { log ERROR 'Refusing to delete UID 0'; return 1; }
    case $U_UID in
        planned_*) ;;
        *)
            # Check both effective and real UID. Treat pgrep errors as unsafe.
            for U_FLAG in -u -U; do
                pgrep "$U_FLAG" "$U_UID" '.*' > /dev/null 2>&1
                U_RC=$?
                if [ "$U_RC" = 0 ]; then log ERROR "User $1 has running processes"; return 1; fi
                if [ "$U_RC" != 1 ]; then log ERROR "pgrep failed for $1 (status $U_RC)"; return 1; fi
            done
            ;;
    esac
    U_NAME=$1
    U_REMOVE=$2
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
        all_users > "$WORK_DIR/check.db" || return 1
        if awk -F: -v name="$U_NAME" -v home="$U_HOME" '
            $1!=name && (index($6,home "/")==1 || index(home,$6 "/")==1 || $6==home) { found=1 }
            END { exit !found }' "$WORK_DIR/check.db"; then
            log ERROR 'Home overlaps another account home'; return 1
        fi
        set -- "$@" -r
    fi
    run_command "$@" "$U_NAME" || return 1
    if [ "$DRY_RUN" = 1 ]; then dry_remove_user "$U_NAME" || return 1; fi
)
