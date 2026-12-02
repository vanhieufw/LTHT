#!/bin/sh
# Generate a task plan from a roster. Applying it is a separate operation.
set -eu
export LC_ALL=C

usage() {
    printf 'Usage: sh import-roster.sh -f ROSTER.csv [-b HOME_BASE] [-s SHELL]\n'
}

fail() {
    printf '%s\n' "$1" >&2
    exit 2
}

valid_path() {
    case $1 in /*) ;; *) return 1 ;; esac
    case $1 in
        /|/\ *|*/|*//*|*/./*|*/../*|*/.|*/..|*[!A-Za-z0-9_./\ -]*) return 1 ;;
    esac
}

roster=
home_base=/home
login_shell=/bin/sh
while getopts ':f:b:s:h' option; do
    case $option in
        f) roster=$OPTARG ;;
        b) home_base=$OPTARG ;;
        s) login_shell=$OPTARG ;;
        h) usage; exit 0 ;;
        :) fail "Option -$OPTARG requires an argument" ;;
        \?) fail "Unknown option -$OPTARG" ;;
    esac
done
shift "$((OPTIND - 1))"
if [ "$#" -ne 0 ] || [ -z "$roster" ]; then
    usage >&2
    exit 2
fi

case $roster in /*) ;; *) roster=./$roster ;; esac
[ -f "$roster" ] && [ -r "$roster" ] || fail "Cannot read roster: $roster"
case $home_base in
    *' '*) fail 'Home base may not contain spaces' ;;
    /) ;;
    *) valid_path "${home_base%/}" || fail 'Invalid absolute home base' ;;
esac
home_base=${home_base%/}
valid_path "$login_shell" || fail 'Invalid absolute shell path'

case $0 in /*) script_path=$0 ;; *) script_path=./$0 ;; esac
script_dir=$(CDPATH= cd "${script_path%/*}" && pwd) || fail 'Cannot locate the roster parser'
. "$script_dir/lib/common.sh"
login_max=$(login_name_limit "$(uname -s)")
records=$(awk -v max_login="$login_max" -f "$script_dir/lib/roster.awk" "$roster") || exit 2

printf '%s\n' "$records" | awk -F '|' -v base="$home_base" -v shell="$login_shell" '
    function add_group(name) {
        if (name != "" && !(name in groups)) {
            groups[name] = 1
            group_count++
            printf "GROUP_ADD:%s:-\n", name
        }
    }
    {
        add_group($4)
        add_group($5)
        users[NR] = "USER_PROVISION:" $2 ":" $3 ":" $4 ":" $5 ":" base "/" $2 ":" shell
    }
    END {
        for (i = 1; i <= NR; i++) print users[i]
        printf "Imported %d roster row(s), %d unique group(s).\n", NR, group_count > "/dev/stderr"
    }
' || exit 2
