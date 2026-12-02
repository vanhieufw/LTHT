#!/bin/sh
# Read-only audit of the accounts and paths declared by the input files.
set -u
PATH=/usr/sbin:/usr/bin:/sbin:/bin
LC_ALL=C
export PATH LC_ALL

usage() {
    printf '%s\n' 'Usage: sh audit.sh -f ROSTER.csv [-p DIR_TASKS.conf]' \
        '  -f FILE  Audit the users and groups named in a roster' \
        '  -p FILE  Also audit directories declared by DIR_PERM tasks' \
        '  -h       Show this help' \
        'Exit status: 0 for matches, 1 for missing items or drift, 2 for input/setup errors.'
}

ROSTER=
PERMISSIONS=
while getopts ':f:p:h' OPTION; do
    case $OPTION in
        f) ROSTER=$OPTARG ;;
        p) [ -n "$OPTARG" ] || { usage >&2; exit 2; }; PERMISSIONS=$OPTARG ;;
        h) usage; exit 0 ;;
        *) usage >&2; exit 2 ;;
    esac
done
shift $((OPTIND - 1))
if [ -z "$ROSTER" ] || [ "$#" -ne 0 ]; then usage >&2; exit 2; fi

input_path() {
    if [ ! -f "$1" ] || [ ! -r "$1" ]; then
        printf 'Input must be a readable regular file: %s\n' "$1" >&2
        return 2
    fi
    case $1 in /*) INPUT_PATH=$1 ;; *) INPUT_PATH=$PWD/$1 ;; esac
}

input_path "$ROSTER" || exit 2
ROSTER=$INPUT_PATH
if [ -n "$PERMISSIONS" ]; then
    input_path "$PERMISSIONS" || exit 2
    PERMISSIONS=$INPUT_PATH
fi

BASE_DIR=$(CDPATH= cd -P "$(dirname "$0")" && pwd) || exit 2
. "$BASE_DIR/lib/common.sh" || exit 2
. "$BASE_DIR/lib/parser.sh" || exit 2
OS=$(uname -s) || exit 2
case $OS in NetBSD|Linux) ;; *) printf 'Unsupported OS: %s\n' "$OS" >&2; exit 2 ;; esac
require_commands awk getent || exit 2
DRY_RUN=0

ROSTER_ROWS=$(awk -f "$BASE_DIR/lib/roster.awk" "$ROSTER") || exit 2
DIRECTORY_ROWS=
if [ -n "$PERMISSIONS" ]; then
    require_commands stat || exit 2
    TASKS=$(parse_tasks "$PERMISSIONS") || exit 2
    # Validate every operation. As with main.sh, the last declaration governs each path.
    DIRECTORY_ROWS=$(printf '%s\n' "$TASKS" | awk -F'|' '
        $2 != "DIR_PERM" {
            print "Line " $1 ": expected a DIR_PERM task" > "/dev/stderr"
            bad=1
            next
        }
        { row[NR]=$0; path[NR]=$3; last[$3]=NR }
        END {
            if (bad) exit 1
            for (i=1; i<=NR; i++) if (last[path[i]]==i) print row[i]
        }') || exit 2
fi

# safe_path uses the same diagnostics as the management script.
log() { printf '%s\n' "$2" >&2; }

csv_row() {
    if [ "$1" != match ]; then DRIFT=1; fi
    printf '%s\n' "$@" | awk '{
        if (NR>1) printf ","
        # Prevent spreadsheet evaluation and keep account values on one CSV line.
        if ($0 ~ /^[[:space:][:cntrl:]]*([=+@-]|\357\274\235|\357\274\213|\357\274\240|\357\274\215)/)
            $0 = "\047" $0
        gsub(/[[:cntrl:]]/, "?", $0)
        gsub(/"/, "\"\"", $0)
        printf "\"%s\"", $0
    }
    END { printf "\r\n" }'
}

compare_values() {
    if [ "$4" = "$5" ]; then csv_row match "$@"; else csv_row drift "$@"; fi
}

# getent uses 2 for an unknown key. Other lookup failures invalidate the report.
lookup_id() {
    LOOKUP_ID=
    if LOOKUP_RECORD=$("$1"_record "$2" 2>/dev/null); then
        LOOKUP_ID=$(printf '%s\n' "$LOOKUP_RECORD" | record_field 3)
        case $LOOKUP_ID in ''|*[!0-9]*) ;; *) return 0 ;; esac
    elif [ "$?" -eq 2 ]; then
        return 0
    fi
    printf 'Cannot look up %s: %s\n' "$1" "$2" >&2
    return 2
}

audit_user() {
    lookup_id user "$1" || return 2
    if [ -z "$LOOKUP_ID" ]; then csv_row missing user "$1" exists yes no; return; fi

    csv_row match user "$1" exists yes yes || return 2
    actual_gid=$(printf '%s\n' "$LOOKUP_RECORD" | record_field 4)
    gecos=$(printf '%s\n' "$LOOKUP_RECORD" | record_field 5)
    compare_values user "$1" display_name "$2" "${gecos%%,*}" || return 2

    lookup_id group "$3" || return 2
    if [ -n "$LOOKUP_ID" ]; then
        compare_values user "$1" primary_gid "$LOOKUP_ID" "$actual_gid" || return 2
    fi
    if [ -n "$4" ]; then
        lookup_id group "$4" || return 2
        if [ -n "$LOOKUP_ID" ]; then
            actual_role=
            if is_member "$1" "$4" 2>/dev/null; then actual_role=$4; fi
            compare_values user "$1" membership "$4" "$actual_role" || return 2
        fi
    fi
}

audit_directory() {
    if ! safe_path "$1"; then csv_row drift directory "$1" state directory unsafe_path; return; fi
    if [ ! -d "$1" ]; then csv_row missing directory "$1" state directory missing; return; fi
    csv_row match directory "$1" state directory directory || return 2

    state=$(directory_state "$1") || return 2
    IFS='|' read -r actual_uid actual_dir_gid actual_mode <<EOF
$state
EOF
    case $actual_uid:$actual_dir_gid:$actual_mode in
        :*|*::*|*:|*[!0-9:]*)
            printf 'Cannot read directory metadata: %s\n' "$1" >&2
            return 2
            ;;
    esac

    lookup_id user "$2" || return 2
    if [ -n "$LOOKUP_ID" ]; then
        compare_values directory "$1" owner_uid "$LOOKUP_ID" "$actual_uid" || return 2
    else
        csv_row missing directory "$1" owner_account "$2" '' || return 2
    fi
    lookup_id group "$3" || return 2
    if [ -n "$LOOKUP_ID" ]; then
        compare_values directory "$1" group_gid "$LOOKUP_ID" "$actual_dir_gid" || return 2
    else
        csv_row missing directory "$1" group_account "$3" '' || return 2
    fi
    compare_values directory "$1" mode "$4" "$actual_mode"
}

generate_report() {
    DRIFT=0
    groups=$(printf '%s\n' "$ROSTER_ROWS" | awk -F'|' '
        !seen[$4]++ { print $4 }
        $5 != "" && !seen[$5]++ { print $5 }') || return 2
    while IFS= read -r group; do
        lookup_id group "$group" || return 2
        if [ -n "$LOOKUP_ID" ]; then
            csv_row match group "$group" exists yes yes || return 2
        else
            csv_row missing group "$group" exists yes no || return 2
        fi
    done <<EOF
$groups
EOF

    while IFS='|' read -r line username full_name class role; do
        audit_user "$username" "$full_name" "$class" "$role" || return 2
    done <<EOF
$ROSTER_ROWS
EOF

    if [ -n "$DIRECTORY_ROWS" ]; then
        while IFS='|' read -r line operation target owner group mode; do
            audit_directory "$target" "$owner" "$group" "$mode" || return 2
        done <<EOF
$DIRECTORY_ROWS
EOF
    fi
    return "$DRIFT"
}

RESULT=0
REPORT=$(generate_report) || RESULT=$?
if [ "$RESULT" -gt 1 ]; then exit 2; fi
printf '%s\r\n' 'status,kind,target,field,expected,actual' || exit 2
printf '%s\n' "$REPORT" || exit 2
exit "$RESULT"
