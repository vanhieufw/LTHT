#!/bin/sh
# Non-mutating parser and dry-run tests for the extended task format.
set -eu
BASE_DIR=$(CDPATH= cd -P "$(dirname "$0")/.." && pwd)
WORK_DIR=$(mktemp -d "${TMPDIR:-/tmp}/ltht-account-tests.XXXXXXXXXX")
trap 'rm -f "$WORK_DIR"/*; rmdir "$WORK_DIR"' 0
. "$BASE_DIR/lib/common.sh"
. "$BASE_DIR/lib/parser.sh"
. "$BASE_DIR/lib/user_ops.sh"

cat > "$WORK_DIR/input" <<'EOF'
USER_PROVISION:lab_mai:Nguyễn Thị Mai:labclass:labrole:/home/lab_mai:/bin/sh
USER_MOD:lab_mai:PRIMARY_GROUP:labrole
USER_MOD:lab_mai:REMOVE_GROUP:labclass
USER_MOD:lab_mai:EXPIRE:2030-06-01
USER_MOD:lab_mai:EXPIRE:-
USER_DEL:lab_mai:yes:/var/backups/ltht
EOF
cat > "$WORK_DIR/expected" <<'EOF'
1|USER_PROVISION|lab_mai|Nguyễn Thị Mai|labclass|labrole|/home/lab_mai|/bin/sh
2|USER_MOD|lab_mai|PRIMARY_GROUP|labrole
3|USER_MOD|lab_mai|REMOVE_GROUP|labclass
4|USER_MOD|lab_mai|EXPIRE|2030-06-01|22066
5|USER_MOD|lab_mai|EXPIRE|-|0
6|USER_DEL|lab_mai|yes|/var/backups/ltht
EOF
parse_tasks "$WORK_DIR/input" > "$WORK_DIR/actual"
diff -u "$WORK_DIR/expected" "$WORK_DIR/actual"

for line in 'USER_MOD:lab_mai:EXPIRE:2100-02-29' 'USER_MOD:lab_mai:EXPIRE:2030-04-31' \
    'USER_DEL:lab_mai:no:/var/backups/ltht' 'USER_DEL:lab_mai:yes:/home/../archive'; do
    printf '%s\n' "$line" > "$WORK_DIR/input"
    if parse_tasks "$WORK_DIR/input" > "$WORK_DIR/actual" 2>/dev/null; then
        printf 'Invalid task accepted: %s\n' "$line" >&2
        exit 1
    fi
done

printf '%s\n' 'USER_PROVISION:seventeen_charsxx:Long Name:labclass::/home/test:/bin/sh' > "$WORK_DIR/input"
if LOGIN_NAME_LIMIT=16 parse_tasks "$WORK_DIR/input" > "$WORK_DIR/actual" 2>/dev/null; then
    printf 'Accepted a username longer than the target permits\n' >&2
    exit 1
fi

cat > "$WORK_DIR/input" <<'EOF'
# group database
labclass:*:12001:lab_mai,lab_tung,lab_maian,lab_mai
labrole:*:12002:lab_mai,lab_tung
EOF
cat > "$WORK_DIR/expected" <<'EOF'
# group database
labclass:*:12001:lab_tung,lab_maian
labrole:*:12002:lab_mai,lab_tung
EOF
filter_group_member lab_mai labclass < "$WORK_DIR/input" > "$WORK_DIR/actual"
diff -u "$WORK_DIR/expected" "$WORK_DIR/actual"

OS=NetBSD
DRY_RUN=1
log() { :; }
valid_shell() { :; }
run_private() { printf '%s\n' "$@" > "$WORK_DIR/private.args"; }
run_command() { printf '%s\n' "$@" > "$WORK_DIR/command.args"; }
printf '%s\n' 'labclass:*:12001:' 'labrole:*:12002:' > "$WORK_DIR/groups.db"
: > "$WORK_DIR/users.db"
home=$WORK_DIR/lab_mai
user_add lab_mai '' labclass labrole "$home" /bin/sh 'Nguyễn Thị Mai'
grep -Fx 'Nguyễn Thị Mai' "$WORK_DIR/private.args" >/dev/null
grep -Fx '*************' "$WORK_DIR/private.args" >/dev/null
test "$(user_record lab_mai | record_field 5)" = 'Nguyễn Thị Mai'
if user_add lab_other '' labclass '' "$home" /bin/sh 'Lab Other'; then
    printf 'Dry-run accepted a planned home twice\n' >&2
    exit 1
fi
user_mod lab_mai PRIMARY_GROUP labrole
test "$(user_record lab_mai | record_field 4)" = 12002
user_mod lab_mai ADD_GROUP labclass
user_mod lab_mai REMOVE_GROUP labclass
if is_member lab_mai labclass; then
    printf 'Dry-run retained a removed membership\n' >&2
    exit 1
fi
user_mod lab_mai EXPIRE 2030-06-01 22066
grep -Fx 1906502400 "$WORK_DIR/command.args" >/dev/null

# A confirmed backup must reach userdel, including its second safety check.
DRY_RUN=0
user_record() { [ -s "$WORK_DIR/users.db" ] && cat "$WORK_DIR/users.db"; }
all_users() { cat "$WORK_DIR/users.db"; }
pgrep() { return 1; }
backup_home() { return 0; }
run_command() {
    [ "$1" = userdel ] && printf '%s\n' "$@" > "$WORK_DIR/command.args" && : > "$WORK_DIR/users.db"
}
printf '%s\n' 'ltht_backup_test:*:12345:12001::/home/ltht_backup_fixture_absent:/bin/sh' > "$WORK_DIR/users.db"
user_del ltht_backup_test yes /var/backups/ltht
grep -Fx 'ltht_backup_test' "$WORK_DIR/command.args" >/dev/null
printf 'Account extension checks passed.\n'
