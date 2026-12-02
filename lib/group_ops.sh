#!/bin/sh
# Operation return codes: 0 completed/planned, 1 failed, 2 skipped.
group_add() (
    G_EXISTING=$(group_record "$1" 2>/dev/null)
    if [ -n "$G_EXISTING" ]; then
        G_ACTUAL=$(printf '%s\n' "$G_EXISTING" | record_field 3)
        if [ -n "$2" ] && [ "$2" != "$G_ACTUAL" ]; then
            log ERROR "Group $1 exists with GID $G_ACTUAL; requested $2"
            return 1
        fi
        log WARN "Group $1 already exists; skipped"
        return 2
    fi
    if [ -n "$2" ]; then
        all_groups > "$WORK_DIR/check.db" || return 1
        if awk -F: -v gid="$2" '$3==gid { found=1 } END { exit !found }' "$WORK_DIR/check.db"; then
            log ERROR "GID $2 is already in use"
            return 1
        fi
        run_command groupadd -g "$2" "$1" || return 1
    else
        run_command groupadd "$1" || return 1
    fi
    if [ "$DRY_RUN" = 1 ]; then
        printf '%s:x:%s:\n' "$1" "${2:-auto_$1}" >> "$WORK_DIR/groups.db" || return 1
    fi
)

group_del() (
    G_RECORD=$(group_record "$1" 2>/dev/null)
    if [ -z "$G_RECORD" ]; then
        log WARN "Group $1 is absent; skipped"
        return 2
    fi
    G_GID=$(printf '%s\n' "$G_RECORD" | record_field 3)
    [ "$G_GID" != 0 ] || { log ERROR 'Refusing to delete GID 0'; return 1; }
    all_users > "$WORK_DIR/check.db" || return 1
    if awk -F: -v gid="$G_GID" '$4==gid { found=1 } END { exit !found }' "$WORK_DIR/check.db"; then
        log ERROR "Group $1 is still a primary group"
        return 1
    fi
    if [ -n "$(printf '%s\n' "$G_RECORD" | record_field 4)" ]; then
        log ERROR "Group $1 still has supplementary members"
        return 1
    fi
    run_command groupdel "$1" || return 1
    if [ "$DRY_RUN" = 1 ]; then
        awk -F: -v name="$1" '$1!=name' "$WORK_DIR/groups.db" > "$WORK_DIR/update.db" &&
            mv "$WORK_DIR/update.db" "$WORK_DIR/groups.db" || return 1
    fi
)

netbsd_remove_member() {
    run_command /bin/sh "$BASE_DIR/lib/netbsd_group.sh" "$1" "$2"
}
