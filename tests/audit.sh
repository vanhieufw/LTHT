#!/bin/sh
# Exercise the real audit and parsers with isolated account and stat fixtures.
set -eu
BASE_DIR=$(CDPATH= cd -P "$(dirname "$0")/.." && pwd)
TEST_DIR=$(mktemp -d /tmp/ltht_audit_test.XXXXXXXXXX)
trap 'rm -rf "$TEST_DIR"' 0
export TEST_DIR
mkdir "$TEST_DIR/shared"
touch "$TEST_DIR/file"
ln -s "$TEST_DIR/shared" "$TEST_DIR/link"

PRELUDE='
uname() { printf "%s\n" NetBSD; }
getent() {
    case $1:$2 in
        passwd:an) printf "%s\n" "an:private-credential:101:100:An Nguyen,123:/home/an:/bin/sh" ;;
        passwd:hoa) printf "%s\n" '\''hoa:private-credential:102:200: =SUM("5"): /home/hoa:/bin/sh'\'' ;;
        passwd:broken) return 1 ;;
        group:alpha) printf "%s\n" "alpha:*:100:hoa" ;;
        group:assistant) printf "%s\n" "assistant:*:110:an" ;;
        *) return 2 ;;
    esac
}
stat() {
    case $* in
        *"$TEST_DIR/shared") printf "%s\n" "101|100|42770" ;;
        *) printf "Unexpected stat path: %s\n" "$*" >&2; return 1 ;;
    esac
}
. "$0"
'

audit() {
    wanted=$1
    shift
    actual=0
    sh -c "$PRELUDE" "$BASE_DIR/audit.sh" "$@" > "$TEST_DIR/report.csv" 2> "$TEST_DIR/error" || actual=$?
    if [ "$actual" -ne "$wanted" ]; then
        printf 'Expected exit %s, got %s\n' "$wanted" "$actual" >&2
        cat "$TEST_DIR/report.csv" "$TEST_DIR/error" >&2
        exit 1
    fi
    if grep -F private-credential "$TEST_DIR/report.csv" "$TEST_DIR/error" >&2; then exit 1; fi
}

row() {
    if ! grep -F -q "$1" "$TEST_DIR/report.csv"; then
        printf 'Expected CSV row containing %s\n' "$1" >&2
        cat "$TEST_DIR/report.csv" >&2
        exit 1
    fi
}

printf 'username,full_name,class,role\nan,An Nguyen,alpha,assistant\n' > "$TEST_DIR/roster.csv"
printf 'DIR_PERM:%s/shared:an:alpha:0700\nDIR_PERM:%s/shared:an:alpha:2770\n' "$TEST_DIR" "$TEST_DIR" > "$TEST_DIR/dirs.conf"
audit 0 -f "$TEST_DIR/roster.csv" -p "$TEST_DIR/dirs.conf"
row 'status,kind,target,field,expected,actual'
row '"match","user","an","display_name","An Nguyen","An Nguyen"'
row '"match","user","an","primary_gid","100","100"'
row '"match","user","an","membership","assistant","assistant"'
row '"match","directory","'"$TEST_DIR"'/shared","mode","2770","2770"'

printf 'hoa,Hoa Tran,alpha,assistant\nlost,Absent User,missing_group,\n' >> "$TEST_DIR/roster.csv"
printf 'DIR_PERM:%s/shared:hoa:assistant:0750\nDIR_PERM:%s/link:an:alpha:2770\nDIR_PERM:%s/file/child:an:alpha:2770\nDIR_PERM:%s/missing:an:alpha:2770\n' \
    "$TEST_DIR" "$TEST_DIR" "$TEST_DIR" "$TEST_DIR" > "$TEST_DIR/dirs.conf"
audit 1 -f "$TEST_DIR/roster.csv" -p "$TEST_DIR/dirs.conf"
row '"drift","user","hoa","primary_gid","100","200"'
row '"drift","user","hoa","membership","assistant",""'
row "\"drift\",\"user\",\"hoa\",\"display_name\",\"Hoa Tran\",\"' =SUM(\"\"5\"\")\""
row '"missing","group","missing_group","exists","yes","no"'
row '"missing","user","lost","exists","yes","no"'
row '"drift","directory","'"$TEST_DIR"'/shared","owner_uid","102","101"'
row '"drift","directory","'"$TEST_DIR"'/shared","group_gid","110","100"'
row '"drift","directory","'"$TEST_DIR"'/shared","mode","0750","2770"'
row '"drift","directory","'"$TEST_DIR"'/link","state","directory","unsafe_path"'
row '"drift","directory","'"$TEST_DIR"'/file/child","state","directory","unsafe_path"'
row '"missing","directory","'"$TEST_DIR"'/missing","state","directory","missing"'
[ "$(grep -F -c '"group","alpha","exists"' "$TEST_DIR/report.csv")" -eq 1 ]

printf 'GROUP_ADD:alpha:100\n' >> "$TEST_DIR/dirs.conf"
audit 2 -f "$TEST_DIR/roster.csv" -p "$TEST_DIR/dirs.conf"
[ ! -s "$TEST_DIR/report.csv" ]
printf 'invalid,last\n' >> "$TEST_DIR/roster.csv"
audit 2 -f "$TEST_DIR/roster.csv"
[ ! -s "$TEST_DIR/report.csv" ]
printf 'username,full_name,class,role\nbroken,Broken Lookup,alpha,\n' > "$TEST_DIR/roster.csv"
audit 2 -f "$TEST_DIR/roster.csv"
[ ! -s "$TEST_DIR/report.csv" ]

printf '%s\n' 'Audit CSV integration checks passed.'
