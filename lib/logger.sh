#!/bin/sh
init_logger() {
    LOG_DIR=$BASE_DIR/logs
    LOG_FILE=$LOG_DIR/execution.log
    if [ -L "$LOG_DIR" ] || [ -L "$LOG_FILE" ]; then
        printf '%s\n' 'Refusing a symbolic-link log destination.' >&2
        return 1
    fi
    mkdir -p "$LOG_DIR" && chmod 700 "$LOG_DIR" || return 1
    # Keep one append descriptor open. Never log raw task lines or passwords.
    : >> "$LOG_FILE" && chmod 600 "$LOG_FILE" || return 1
    exec 3>> "$LOG_FILE"
    LOG_READY=1
}

log() {
    L_LEVEL=$1
    shift
    L_TEXT="$(date '+%Y-%m-%dT%H:%M:%S%z') [PID=$$] [$L_LEVEL] $*"
    printf '%s\n' "$L_TEXT"
    if [ "${LOG_READY:-0}" = 1 ]; then
        printf '%s\n' "$L_TEXT" >&3 || return 1
    fi
}

command_text() (
    for C_ARG do
        C_QUOTED=$(printf '%s' "$C_ARG" | sed "s/'/'\\\\''/g")
        printf " '%s'" "$C_QUOTED"
    done
)

run_command() (
    C_DISPLAY=$(command_text "$@")
    if [ "$DRY_RUN" = 1 ]; then
        log INFO "PLAN:$C_DISPLAY"
        return 0
    fi
    log INFO "RUN:$C_DISPLAY" || return 1
    "$@" > "$WORK_DIR/command.out" 2>&1
    C_RC=$?
    while IFS= read -r C_LINE || [ -n "$C_LINE" ]; do
        log INFO "OUTPUT: $C_LINE" || return 1
    done < "$WORK_DIR/command.out"
    if [ "$C_RC" -ne 0 ]; then
        log ERROR "Command failed with status $C_RC"
        return 1
    fi
)

# Suppress both argv and command output for password-bearing commands.
run_private() (
    C_DESCRIPTION=$1
    shift
    if [ "$DRY_RUN" = 1 ]; then
        log INFO "PLAN: $C_DESCRIPTION"
        return 0
    fi
    log INFO "RUN: $C_DESCRIPTION" || return 1
    if "$@" > "$WORK_DIR/secret.out" 2>&1; then
        : > "$WORK_DIR/secret.out"
        return 0
    fi
    : > "$WORK_DIR/secret.out"
    log ERROR 'Password-bearing command failed; its output was suppressed.'
    return 1
)

summary_report() {
    printf '\n%-27s %s\n' 'Summary Report' "PID=$$"
    printf '%-27s %s\n' 'Tasks processed:' "$TOTAL" 'Succeeded:' "$SUCCEEDED" \
        'Planned (dry-run):' "$PLANNED" 'Skipped:' "$SKIPPED" 'Failed:' "$FAILED"
    printf '%-27s %s\n' 'Log:' "$LOG_FILE"
    log INFO "SUMMARY total=$TOTAL succeeded=$SUCCEEDED planned=$PLANNED skipped=$SKIPPED failed=$FAILED"
}
