#!/bin/sh

backup_absolute_path() {
    case $1 in
        /|*//*|*/./*|*/../*|*/.|*/..|*/|*[!A-Za-z0-9_./\ -]*) return 1 ;;
        /*) return 0 ;;
        *) return 1 ;;
    esac
}

# A root-owned sticky ancestor such as /tmp can host a protected root-owned child.
backup_trusted_directory() (
    B_CHECK=$1
    safe_path "$B_CHECK" || return 1
    while :; do
        if [ ! -d "$B_CHECK" ]; then
            log ERROR "Expected an existing directory: $B_CHECK"
            return 1
        fi
        B_STATE=$(directory_state "$B_CHECK")
        B_MODE=${B_STATE##*|}
        case $B_STATE in
            0\|*\|[0-7][0-7][0-7][0-7]) ;;
            *) log ERROR "Directory must be controlled by root: $B_CHECK"; return 1 ;;
        esac
        case $B_MODE in
            ??[2367]?|???[2367])
                case $B_CHECK:$B_MODE in
                    "$1":*|*:[0246]???)
                        log ERROR "Directory can be written by group or other users: $B_CHECK"
                        return 1
                        ;;
                esac
                ;;
        esac
        [ "$B_CHECK" != / ] || return 0
        B_CHECK=${B_CHECK%/*}
        B_CHECK=${B_CHECK:-/}
    done
)

backup_home_identity() {
    [ -d "$1" ] && [ ! -L "$1" ] || return 1
    case $OS in
        NetBSD) stat -f '%d:%i' "$1" ;;
        Linux) stat -c '%d:%i' "$1" ;;
        *) return 1 ;;
    esac
}

backup_mount_points() (
    case $OS in
        NetBSD)
            B_MOUNT_LIST=$(mount) || return 1
            printf '%s\n' "$B_MOUNT_LIST" | awk '
                match($0, / on .* type /) { print "-", substr($0,RSTART+4,RLENGTH-10) }'
            ;;
        Linux) awk '{ print $1, $5 }' /proc/self/mountinfo ;;
        *) return 1 ;;
    esac
)

backup_mount_safe() (
    B_MOUNTS=$(backup_mount_points) || { log ERROR 'Could not read the mount table'; return 1; }
    if ! printf '%s\n' "$B_MOUNTS" | awk -v home="$1" '
        NF>=2 { entries++ }
        $2==home || index($2,home "/")==1 { mounted=1 }
        END { exit (mounted || !entries) }'; then
        log ERROR "Could not rule out a mounted filesystem in $1"
        return 1
    fi
)

archive_home() {
    # A relative operand preserves the subtree without storing absolute paths.
    if ! tar -czf "$B_PART" --format pax --acls --xattrs -C "$B_PARENT" "./${B_HOME##*/}" \
            > /dev/null 2> "$B_DIAGNOSTICS" || [ -s "$B_DIAGNOSTICS" ]; then
        log ERROR "tar reported a problem backing up $B_HOME"
        return 1
    fi
    if ! chmod 600 "$B_PART" || ! (gzip -t "$B_PART" && tar -tf "$B_PART") > /dev/null 2>&1; then
        log ERROR "Could not verify the archive for $B_HOME"
        return 1
    fi
    if [ "$(backup_home_identity "$B_HOME")" != "$B_HOME_ID" ]; then
        log ERROR "Home changed during backup: $B_HOME"
        return 1
    fi
    backup_mount_safe "$B_HOME" && rm -f "$B_DIAGNOSTICS" && mv "$B_PART" "$B_ARCHIVE"
}

backup_home() (
    B_NAME=$1 B_HOME=$2 B_DESTINATION=$3
    if ! backup_absolute_path "$B_HOME" || ! backup_absolute_path "$B_DESTINATION"; then
        log ERROR 'Home and backup destination must be canonical absolute directory paths'
        return 1
    fi
    case $B_DESTINATION in
        "$B_HOME"|"$B_HOME"/*) log ERROR 'Backup destination must be outside the home'; return 1 ;;
    esac
    safe_path "$B_HOME" && backup_trusted_directory "$B_DESTINATION" || return 1

    B_PARENT=${B_HOME%/*}
    B_PARENT=${B_PARENT:-/}
    # The dry-run account model can contain a home that USER_ADD only planned.
    if [ "$DRY_RUN" = 0 ] || [ -d "$B_HOME" ]; then
        backup_trusted_directory "$B_PARENT" || return 1
        B_HOME_ID=$(backup_home_identity "$B_HOME") || {
            log ERROR "Cannot back up a missing or inaccessible home: $B_HOME"
            return 1
        }
    fi
    if [ "$DRY_RUN" = 1 ]; then
        log INFO "PLAN: archive and verify $B_HOME in $B_DESTINATION, then require yes and refresh the backup before deleting $B_NAME"
        return $?
    fi
    backup_mount_safe "$B_HOME" || return 1
    if ! ( : <> /dev/tty ) 2>/dev/null; then
        log ERROR 'Home deletion with a backup requires a controlling terminal'
        return 1
    fi
    exec 4<> /dev/tty

    # Ignore inherited options that can change how tar traverses or reads paths.
    unset TAR_OPTIONS TAR_READER_OPTIONS TAR_WRITER_OPTIONS GZIP
    umask 077
    B_ARCHIVE_DIR=
    trap 'if [ -n "$B_ARCHIVE_DIR" ]; then
        rm -f "$B_ARCHIVE_DIR/home.tar.gz.part" "$B_ARCHIVE_DIR/tar.stderr"
        rmdir "$B_ARCHIVE_DIR" 2>/dev/null || :
    fi' 0
    trap 'exit 1' HUP INT TERM
    B_ARCHIVE_DIR=$(mktemp -d "$B_DESTINATION/$B_NAME.XXXXXXXXXX") || {
        log ERROR "Could not create a private directory in $B_DESTINATION"
        return 1
    }

    B_ARCHIVE=$B_ARCHIVE_DIR/home.tar.gz
    B_PART=$B_ARCHIVE.part
    B_DIAGNOSTICS=$B_ARCHIVE_DIR/tar.stderr
    archive_home || return 1
    log SUCCESS "Verified home backup: $B_ARCHIVE" || return 1

    if ! printf 'Verified backup for %s\n%s\nType yes to delete the account and home: ' "$B_NAME" "$B_ARCHIVE" >&4 ||
        ! IFS= read -r B_ANSWER <&4; then
        log ERROR "Could not read confirmation for $B_NAME; backup retained at $B_ARCHIVE"
        return 1
    fi
    if [ "$B_ANSWER" != yes ]; then
        log WARN "Deletion declined for $B_NAME; backup retained at $B_ARCHIVE"
        return 2
    fi
    if [ "$(backup_home_identity "$B_HOME")" != "$B_HOME_ID" ]; then
        log ERROR "Home changed during confirmation: $B_HOME"
        return 1
    fi
    # Refresh after the prompt so changes made while waiting are included.
    # A failed refresh leaves the previous verified archive available.
    backup_mount_safe "$B_HOME" && archive_home || return 1
    log SUCCESS "Refreshed and verified home backup: $B_ARCHIVE"
)
