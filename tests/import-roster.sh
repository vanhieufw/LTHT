#!/bin/sh
set -eu

root=$(CDPATH= cd "$(dirname "$0")/.." && pwd)
scratch=$(mktemp -d "${TMPDIR:-/tmp}/ltht-roster.XXXXXXXX")
trap 'rm -f "$scratch"/*; rmdir "$scratch"' 0
trap 'exit 1' HUP INT TERM

fail() {
    printf 'FAIL: %s\n' "$1" >&2
    cat "$scratch/errors" >&2
    exit 1
}

printf '\357\273\277"USERNAME";"full_name";class;role\r\n' > "$scratch/Excel input.csv"
printf 'alice;"Nguyễn An";class_one;learners\r\nbob;"Bob O\047Connor";class_one;learners\r\ncal;Cal Do;class_two;-\r\n' >> "$scratch/Excel input.csv"
cat > "$scratch/expected" <<'EOF'
GROUP_ADD:class_one:-
GROUP_ADD:learners:-
GROUP_ADD:class_two:-
USER_PROVISION:alice:Nguyễn An:class_one:learners:/srv/home/alice:/bin/ksh
USER_PROVISION:bob:Bob O'Connor:class_one:learners:/srv/home/bob:/bin/ksh
USER_PROVISION:cal:Cal Do:class_two::/srv/home/cal:/bin/ksh
EOF
sh "$root/import-roster.sh" -f "$scratch/Excel input.csv" -b /srv/home/ -s /bin/ksh > "$scratch/tasks" 2> "$scratch/errors" || fail 'Excel semicolon CSV should generate tasks'
diff -u "$scratch/expected" "$scratch/tasks" || fail 'groups must precede accounts and occur once'

cat > "$scratch/invalid.csv" <<'EOF'
username,full_name,class,role
alice,Alice,class_one,
alice,Alice Again,class_two,
,Missing Username,class_one,
bob,"Bob ""Bud"" Do",class_one,
carol,Carol,Class Group,
dan,"Dan, Jr",class_one,
eve,"Eve,class_one,
ian,Ian,class_one,wheel
key,Key,class_one,extra,unexpected
EOF
status=0
sh "$root/import-roster.sh" -f "$scratch/invalid.csv" > "$scratch/tasks" 2> "$scratch/errors" || status=$?
[ "$status" -eq 2 ] || fail 'invalid rows must return status 2'
[ ! -s "$scratch/tasks" ] || fail 'invalid rows must withhold the entire plan'
for line in 3 4 5 6 7 8 9 10; do
    grep -q "Line $line:" "$scratch/errors" || fail "missing diagnostic for row $line"
done
grep -q 'first seen on line 2' "$scratch/errors" || fail 'duplicate diagnostic must identify the first row'

printf 'username,full_name,class,role\n' > "$scratch/length.csv"
printf '%s,%0128d,%s,\n' limit_name 1 class_one >> "$scratch/length.csv"
sh "$root/import-roster.sh" -f "$scratch/length.csv" > "$scratch/tasks" 2> "$scratch/errors" || fail '128-byte full names should be accepted'
printf '%s,%0129d,%s,\n' long_name 1 class_one >> "$scratch/length.csv"
status=0
sh "$root/import-roster.sh" -f "$scratch/length.csv" > "$scratch/tasks" 2> "$scratch/errors" || status=$?
[ "$status" -eq 2 ] && [ ! -s "$scratch/tasks" ] || fail '129-byte full names must be rejected'
grep -q 'Line 3:' "$scratch/errors" || fail 'long full name should report its row'

status=0
sh "$root/import-roster.sh" -f "$scratch/Excel input.csv" -b /home/../root > "$scratch/tasks" 2> "$scratch/errors" || status=$?
[ "$status" -eq 2 ] && [ ! -s "$scratch/tasks" ] || fail 'invalid home base must be rejected'

sh "$root/import-roster.sh" -f "$root/examples/roster.csv" > "$scratch/tasks" 2> "$scratch/errors" || fail 'the shipped example must generate tasks'
grep -q '^USER_PROVISION:.*:/home/[^:]*:/bin/sh$' "$scratch/tasks" || fail 'defaults must derive the home and shell'
printf 'PASS: CSV roster import\n'
