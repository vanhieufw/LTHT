# LTHT — User and Group Management

A modular POSIX shell project for **System Programming (CE2037), VKU**.
The program reads an ordered task file, validates its complete syntax, and
manages local groups, users, home directories and shared-directory permissions.
The primary target is **NetBSD 10.1**; a separate Linux branch uses shadow-utils.
Development follows Windows / VS Code → GitHub → SSH → NetBSD.

The [account workflow guide in Vietnamese](docs/ACCOUNT_WORKFLOW_VI.md) covers
Excel CSV import, group and expiration changes, CSV auditing, and verified home
backups before deletion. It includes a short demo for the new commands.

- English — [User guide](docs/USER_GUIDE_EN.md) and [Command and task reference](docs/COMMAND_REFERENCE_EN.md)
- Tiếng Việt — [Hướng dẫn sử dụng](docs/HUONG_DAN_SU_DUNG_VI.md) và [Giải thích lệnh và cú pháp tác vụ](docs/GIAI_THICH_LENH_VI.md)

**Installed lab (2 December 2026):** the source is published on GitHub `main`
and installed at `/home/nguyenvanhieu/LTHT`, with a root-controlled runtime
checkout at `/root/projects/LTHT`. A real NetBSD run completed 21 tasks and
skipped one, with zero failures. Final verification returned **45 PASS, 0 FAIL,
5 SKIP**. See [the validation record](docs/VALIDATION.md) and
[the installed-VM commands](docs/DEMO_VI.md).

## Project overview and learning outcomes

| Outcome | Proposed evidence in this project |
| --- | --- |
| CLO1 | Explain users, groups, processes, account databases and UNIX permissions. |
| CLO2 | Implement modular shell programming, parsing, pipelines and exit-status handling. |
| CLO3 | Apply locking, signal cleanup, input validation, logging and independent verification. |
| CLO4 | Use a shared repository, agreed interfaces, peer review and documented responsibilities. |

This is a proposed evidence mapping. Match the exact CLO wording to the official
course syllabus before submitting the report. The project relates to APUE topics;
it does not reproduce a textbook implementation.

## Directory structure

```text
LTHT/
├── .editorconfig
├── .gitattributes
├── .gitignore
├── README.md
├── main.sh
├── lib/
│   ├── common.sh
│   ├── parser.sh
│   ├── logger.sh
│   ├── group_ops.sh
│   ├── user_ops.sh
│   └── perm_ops.sh
├── examples/
│   └── sample_tasks.conf
├── logs/
│   └── .gitkeep
├── tests/
│   ├── verify.sh
│   └── regression.py
└── docs/
    ├── DEMO_VI.md
    ├── DEFENSE_VI.md
    └── VALIDATION.md
```

`execution.log` is generated under the repository's `logs/`, irrespective of the
calling directory. It is ignored by Git. `common.sh` holds the small checks and
dry-run database helpers shared by the operation modules and verifier.

## System workflow

```mermaid
flowchart TD
    A[Parse CLI and check root] --> B[Acquire atomic directory lock]
    B --> C[Create private temporary workspace and open log]
    C --> D[Parse and validate the entire task file]
    D --> E{Valid syntax?}
    E -->|No| X[Report errors and exit 2]
    E -->|Yes| F{Dry-run?}
    F -->|Yes| G[Snapshot accounts and simulate ordered changes]
    F -->|No| H[Dispatch ordered operations to OS commands]
    G --> I[Count planned, skipped and failed tasks]
    H --> J[Count successful, skipped and failed tasks]
    I --> K[Print summary]
    J --> K
    X --> L[EXIT trap cleans temporary files and owned lock]
    K --> L
```

Syntax errors reject the whole file before any management command runs.
Runtime failures are counted; later independent tasks still run. There is no
transaction or automatic rollback. For example, Linux user creation can succeed
before `chpasswd` fails; this is reported as a partial failed operation.

## Input contract

One operation per line. Both `:` and `,` separators may appear in the same file,
but each line chooses one field separator. A line containing `:` uses `:`.
Otherwise it uses `,`. This is a documented, **unquoted CSV subset**, not an
arbitrary CSV dialect. There is no reliable way to infer the meaning of an
unknown teacher-provided text file without a schema; adapt it as described in
[the demo guide](docs/DEMO_VI.md).

Blank lines and full-line `#` comments are ignored. CR characters are removed,
an initial UTF-8 BOM is accepted, and spaces/tabs around fields are trimmed.
Inline comments and double quotes are unsupported. Internal tabs, controls and
`|` are rejected. Passwords are data, never shell expressions; the parser does
not use `eval` or source the input.

| Operation | Exact fields after operation | Example |
| --- | --- | --- |
| `GROUP_ADD` | group, optional GID | `GROUP_ADD:ltht_dev:24010` |
| `GROUP_DEL` | group | `GROUP_DEL:ltht_temp` |
| `USER_ADD` | user, password, primary group, secondary groups, home, shell | `USER_ADD:ltht_hieu:Demo-2026!:ltht_dev:ltht_qa;ltht_audit:/home/ltht_hieu:/bin/sh` |
| `USER_PROVISION` | user, full name, primary group, secondary groups, home, shell | `USER_PROVISION:ltht_mai:Nguyễn Thị Mai:ltht_dev:ltht_qa:/home/ltht_mai:/bin/sh` |
| `USER_MOD` | user, action, value | `USER_MOD:ltht_hieu:ADD_GROUP:ltht_audit` |
| `USER_DEL` | user, remove home (`yes`/`no`), optional backup directory with `yes` | `USER_DEL:ltht_old:yes:/var/backups/ltht` |
| `DIR_PERM` | path, owner, group, octal mode | `DIR_PERM:/srv/ltht/team:ltht_hieu:ltht_dev:2770` |

Supported modifications:

```text
USER_MOD:ltht_hieu:LOCK:-
USER_MOD:ltht_hieu:UNLOCK:-
USER_MOD:ltht_hieu:SHELL:/bin/sh
USER_MOD:ltht_hieu:ADD_GROUP:ltht_qa
USER_MOD:ltht_hieu:PRIMARY_GROUP:ltht_qa
USER_MOD:ltht_hieu:REMOVE_GROUP:ltht_dev
USER_MOD:ltht_hieu:EXPIRE:2030-06-01
USER_MOD:ltht_hieu:PASSWORD:Another-Demo-2026!
```

The `EXPIRE` action uses a UTC date or `-` to clear it. Change a user's primary
group before removing access to that group. A `REMOVE_GROUP` action removes an
explicit supplementary membership only. NetBSD uses `flock` for this change and
Linux uses `gpasswd`. `USER_PROVISION` creates an account with no usable password
hash and expects a full name of up to 128 UTF-8 bytes. Use `passwd` to enable an
individual account without putting the new password in the roster.

`PASSWORD` is an optional extension. For `LOCK` and `UNLOCK`, keep the fourth
field: it must be empty or `-`. Group names and user names match
`[a-z_][a-z0-9_-]*`, at most 31 bytes. Keywords/actions are case-insensitive;
names remain case-sensitive. GIDs are 1..2147483647; blank or `-` selects the
platform allocator. Modes contain three or four octal digits; `770` and `0770`
are equivalent. Names and ranges are deliberately restricted for portability;
the OS may impose additional constraints.
For example, NetBSD 10.1 allows at most 16 bytes for a new login name. The task
runner checks the target's login-name limit during input validation.

Use `;` for several secondary groups with either separator. With colon fields,
`,` is also accepted inside the secondary-group field. In comma-separated
records use `;`, because a comma would create another field. Blank or `-` means
no secondary groups. At most 16 secondary names are accepted.

Paths are absolute and contain ASCII letters, digits, `_`, `.`, `/`, `-` and
internal spaces. **Home paths cannot contain spaces**: NetBSD account utilities
internally construct shell commands using these paths. Root, trailing slashes, repeated slashes and `.`/`..`
components are rejected. New homes must not already exist. Shells must be
executable regular files listed exactly in `/etc/shells`.

Passwords contain 1..72 bytes after trimming and cannot contain `:`, `,`, `|`,
double quotes, control characters or newlines. The 72-byte limit avoids silent
Blowfish truncation on NetBSD. Sample passwords are public lab credentials.
Do not commit real passwords; keep private task files mode `600` in a protected
directory. Do not run the scripts with `sh -x`, `bash -x` or shell tracing.

## Requirements and installation

Use a disposable VM snapshot for the demonstration. Run root-owned, reviewed
code and input in a trusted directory. Account changes affect the real OS.
No Bash extensions or third-party shell libraries are required.

NetBSD base tools used: `/bin/sh`, `awk`, `sed`, `tr`, `getent`, `id`, `stat`,
`pgrep`, `mktemp`, `groupadd`, `groupdel`, `useradd`, `usermod`, `userdel`,
`pwhash`, and ordinary file utilities. Git is optional; the HTTPS `ftp` method
below works without it. Linux requires the corresponding shadow-utils commands,
including `chpasswd`. Unsupported operating systems are rejected explicitly.

### Download with Git

In the SSH session, clone as your normal account. This requires Git to be
installed by the VM administrator. On a pkgsrc installation its binary may be
under `/usr/pkg/bin`; these download commands are separate from runtime PATH.

```sh
git clone -b main https://github.com/vanhieufw/LTHT.git
cd LTHT
chmod +x main.sh tests/verify.sh
```

For subsequent updates, in this checkout:

```sh
git pull --ff-only origin main
```

### Download using NetBSD ftp over HTTPS

After the first commit has been pushed to GitHub `main`, run in a directory
without an existing `LTHT-main` extraction:

```sh
ftp -o LTHT-main.tar.gz https://codeload.github.com/vanhieufw/LTHT/tar.gz/refs/heads/main
tar -xzf LTHT-main.tar.gz
cd LTHT-main
chmod +x main.sh tests/verify.sh
```

The program named `ftp` supports HTTPS URLs on NetBSD 10.1; GitHub is not an FTP
server. If TLS fails, correct the VM clock, trust certificates and network
configuration rather than disabling verification. An archive has no `.git/`;
download another archive for updates. Git and tar preserve the LF content.

### Run from a trusted root checkout

For a Git checkout at `/home/nguyenvanhieu/LTHT`, prepare a root-controlled copy:

```sh
su -
mkdir -p /root/projects
cp -R /home/nguyenvanhieu/LTHT /root/projects/LTHT
chown -R root:wheel /root/projects/LTHT
chmod -R go-w /root/projects/LTHT
cd /root/projects/LTHT
id -u
uname -s
sh main.sh -h
sh main.sh -f examples/sample_tasks.conf -d
sh main.sh -f examples/sample_tasks.conf
run_status=$?
printf 'Execution exit status: %s\n' "$run_status"
sh tests/verify.sh -f examples/sample_tasks.conf
verify_status=$?
printf 'Verification exit status: %s\n' "$verify_status"
tail -n 30 logs/execution.log
```

Use the actual download path; the `ftp` extraction directory is `LTHT-main`.
Do not copy over a previous root checkout blindly. For updates, inspect the
new code and prepare a fresh root directory. `su -` may require membership in
`wheel`; the VM administrator must grant it or provide a root login. The login
prompt ending in `$` in the supplied screenshot is a normal user session.

The sample leaves five users, three groups, a traversable parent at
`/var/tmp/ltht` and two shared child directories. It
creates then deletes `ltht_remove` with its home, deletes `ltht_keep` while
retaining `/home/ltht_keep`, and deletes `ltht_temp`. The retained home is
intentional evidence of `remove_home=no`. **Replaying the complete lifecycle
sample will reject re-creation of `ltht_keep` because its home already exists.**
Restore the clean VM snapshot for a complete repeat. Existing-user operations
and group creation remain idempotent individually; the script does not silently
adopt an orphan home. See the demo guide for a repeatable group-only probe.

## Platform behaviour and boundaries

- **NetBSD:** `pwhash -b 12` reads plaintext from stdin. `useradd -p` and
  `usermod -p` receive only the resulting hash. Lock/unlock uses `-C yes/no`.
  `usermod -G` adds supplementary membership. `userdel -p no` overrides a
  possible preserve-account default; `-r` requests home removal.
- **Linux:** accounts are created with a locked password, then `chpasswd`
  receives `user:password` on stdin. Lock/unlock uses `usermod -L/-U`.
  Adding a supplementary group uses `usermod -a -G`, preserving other groups.
- Existing groups are skipped if the requested GID agrees; a conflicting GID
  fails. Existing users are skipped without resetting their passwords or other
  attributes. Use explicit modifications for existing users. Absent deletions
  are skipped. A matching shell, membership or directory state is skipped.
- UID 0 modifications/deletions and GID 0 deletion are refused. Groups with
  primary users or supplementary members cannot be deleted through this tool.
  `pgrep -u` and `pgrep -U` check effective/real UID before user deletion;
  process-detection errors block deletion. There is no automatic process kill.
- Home removal is limited to descendants of `/home/` or `/usr/home/`, rejects
  overlapping account homes and symlink components. Retaining a home can leave
  files owned by an unmapped numeric UID. Files outside the home are not removed.
- Directory changes are not recursive. The order is `mkdir -p`, `chown`, then
  `chmod` so ownership changes cannot erase the final special permission bits.
  Intermediate directories use the restrictive `umask 077`; only the final
  directory gets the requested mode. Add explicit DIR_PERM entries for new
  parents that users must traverse, as demonstrated by `/var/tmp/ltht`. An SGID directory does not override a
  creator's umask or automatically make every new file group-writable.
- Password locking does not revoke existing sessions, kill processes or
  necessarily block SSH public-key authentication. Unlocking does not prove a
  usable password or remove unrelated expiry restrictions.
- This project manages **local lab accounts**. NSS lookups use `getent`, but
  LDAP/NIS account administration is outside its scope. Accounts modified by
  another administrator may invalidate the dry-run snapshot or prechecks.
- Filesystem prechecks are not atomic against hostile writers. Use trusted
  parent directories. The application lock serializes this program and its
  verifier, not every other account-management tool on the machine.

## Dry-run, locking and exit statuses

Root is required even for `-d`. Dry-run prints commands with secrets redacted and
updates a private model of users/groups, so later operations can refer to earlier
planned creations/deletions. It never hashes passwords, calls account mutation
tools, or changes managed homes/shared-directory permissions. It still creates
the lock, private temporary data and `logs/execution.log`, and secures the log
destination. It cannot predict every command failure, filesystem state change or
future UID/GID allocation; it is not proof that a real run will succeed.

The path `/tmp/ltht_usermgmt.lock` is an atomically created **directory**, holding
a PID file. An existing file, directory or symlink blocks acquisition. Only the
holder removes its own lock. `trap` on exit, INT, TERM and HUP cleans known private
files. SIGKILL, a crash or power loss can leave a stale lock. Inspect the PID and
active processes before removing only a confirmed stale lock; see the demo guide.

| Exit status | Meaning |
| --- | --- |
| `0` | All tasks completed/planned/skipped; or verifier has no failed checks. |
| `1` | At least one runtime task / verification assertion failed. |
| `2` | Usage, root, dependency, input-validation, setup or lock error. |
| `130`, `143`, `129` | Interrupted by INT, TERM or HUP, respectively. |

The summary counts **tasks**, not individual subprocesses. A partial task is
failed. Malformed files report parser errors before the processed-task count
increases. Interrupted totals can include an in-progress task without a final
classification. Logs include timestamp, timezone offset, PID and severity.
Password-bearing command arguments and output are suppressed. A NetBSD hash
still passes through `useradd/usermod -p` process arguments as required by that
interface; root and process inspection facilities can observe it temporarily.

## Verification and development tests

`tests/verify.sh` acquires the same lock and reduces the input stream to final
expectations. It checks groups/GIDs, user existence, primary and supplementary
groups, home existence, final shell, explicit password-lock state, known
deleted/retained homes and directory numeric owner/GID/mode. It displays `id`,
`getent group` and `ls -ld` evidence with PASS/FAIL results.

Password authentication is deliberately reported as **SKIP**, not PASS. For an
isolated USER_DEL without a previous USER_ADD in the input, the original home is
unknown and its deletion policy is also SKIP. PASS therefore means the checked
postconditions hold; it does not establish that every requested command ran or
that credentials work. A pre-existing user skipped by USER_ADD may have different
attributes, which the verifier correctly reports as a mismatch. Do not verify a
dry-run as if its planned changes had happened.

Run development tests as an ordinary Linux/WSL user:

```sh
python3 tests/regression.py
```

Python and Bash are development-test dependencies only. The regression harness
replaces OS account commands with doubles inside child shells, stores fixtures
under private `/tmp` directories and exercises both OS branches without changing
real accounts. It requires `dash`, `bash` and Python 3. See
[validation evidence](docs/VALIDATION.md) for results and untested boundaries.

## Team members and responsibilities

**Proposed work allocation, not a claim of completed contributions.** Nguyễn Văn
Hiếu currently implements the project. The other members should perform and
record the proposed reviews, tests and documentation work before the team claims
that evidence. Update this table and link actual commits/reviews before submission.

| Member | Student ID | Proposed responsibility | Planned share |
| --- | --- | --- | --- |
| Nguyễn Văn Hiếu | 24IT067 | Integration, CLI, locking, signal cleanup and release checklist | 25% |
| Lê Sỹ Bách | 24IT015 | Parser/input review, malformed-file cases and import adaptation | 25% |
| Hoàng Văn Hưng | 24IT086 | NetBSD user/group command review, credentials and lifecycle checks | 25% |
| Đặng Công Tùng | 24IT300 | Permission/verifier review, README and demo evidence | 25% |

Agree on the canonical parser format and the operation return codes (`0` success,
`1` failure, `2` skip); review another member's area, then record actual evidence.

## Reference documentation

- [NetBSD 10.1 useradd(8)](https://man.netbsd.org/NetBSD-10.1/useradd.8)
- [NetBSD usermod(8)](https://man.netbsd.org/NetBSD-10.0/usermod.8)
- [NetBSD 10.1 userdel(8)](https://man.netbsd.org/NetBSD-10.1/userdel.8)
- [NetBSD 10.1 pwhash(1)](https://man.netbsd.org/NetBSD-10.1/pwhash.1)
- [NetBSD 10.1 crypt(3)](https://man.netbsd.org/NetBSD-10.1/crypt.3)
- [NetBSD 10.1 passwd(5)](https://man.netbsd.org/NetBSD-10.1/passwd.5)
- [NetBSD 10.1 pgrep(1)](https://man.netbsd.org/NetBSD-10.1/pgrep.1)
- [NetBSD 10.1 chmod(1)](https://man.netbsd.org/NetBSD-10.1/chmod.1)
- [NetBSD 10.1 stat(1)](https://man.netbsd.org/NetBSD-10.1/stat.1)
- [NetBSD 10.1 ftp(1)](https://man.netbsd.org/NetBSD-10.1/ftp.1)
- [NetBSD 10.1 open(2)](https://man.netbsd.org/NetBSD-10.1/open.2)
- [NetBSD 10.1 mkdir(2)](https://man.netbsd.org/NetBSD-10.1/mkdir.2)
- [Linux shadow-utils documentation](https://github.com/shadow-maint/shadow/tree/master/man)
