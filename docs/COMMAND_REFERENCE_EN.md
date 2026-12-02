# LTHT Command and Task Reference

A `.conf` file describes the tasks for LTHT to run. `main.sh` validates the entire file before applying tasks in order. Use `audit.sh` and `tests/verify.sh` to inspect the resulting system state. [English user guide](USER_GUIDE_EN.md) · [Vietnamese version](GIAI_THICH_LENH_VI.md)

## Commands for day-to-day use and the demonstration

| Command | What it does |
| --- | --- |
| `git clone https://github.com/vanhieufw/LTHT.git` | Downloads the repository into a directory named `LTHT`. |
| `cd LTHT` | Changes the terminal's working directory to the project directory. |
| `su -` | Starts a login session as `root` on NetBSD. Enter the password directly in the terminal. |
| `id -u` | Prints the current user's numeric ID. `0` is the UID for `root`. |
| `uname -sr` | Prints the operating system name and kernel release. |
| `umask 077` | Restricts default permissions for files and directories created by the shell. |
| `sh import-roster.sh -f roster.csv > roster-tasks.conf` | Runs the importer. `-f` selects the CSV and `>` saves the plan to the file on the right. `-b` sets the parent for home directories and `-s` selects the login shell. |
| `sh main.sh -f roster-tasks.conf -d` | Previews changes using a simulated system state. A dry run still writes a log and creates temporary files. |
| `sh main.sh -f roster-tasks.conf` | Applies the tasks to the system. The execution log is `logs/execution.log`. |
| `sh tests/verify.sh -f roster-tasks.conf` | Checks the final state against the tasks. `PASS`, `FAIL`, and `SKIP` count individual checks. |
| `sh audit.sh -f roster.csv -p expected-dirs.conf > audit.csv` | Exports a roster audit. `-p` also checks the expected directory permissions. |
| `sh examples/demo.sh` | Runs the full demonstration and cleans up its temporary accounts, groups, and home directories. |
| `tail -n 20 logs/execution.log` | Shows the last 20 lines of the execution log. |
| `id an01` | Shows the UID, primary GID, and group memberships for `an01`. |
| `getent passwd an01` and `getent group ltht_qa` | Look up the account and group records by name. |
| `ls -ld /var/tmp/ltht_roster_demo` | Shows the directory's own permissions, owner, and group. |
| `passwd an01` | Sets or changes the account password through a terminal prompt. |
| `echo $?` | Prints the previous command's exit code. Run it immediately after the command you want to check. |

`&&` runs the command on the right only when the command on the left returns `0`. The `>` operator overwrites an existing output file. Use a new report name to retain the result of an earlier run.

## Task file syntax

Put one operation per line. Use `:` or `,` to separate fields as described in the README. LTHT skips blank lines and lines beginning with `#`. The examples below use `:`. [Input format](../README.md#input-contract)

| Example task | What the system does |
| --- | --- |
| `GROUP_ADD:ltht_qa:-` | Creates a group and lets the system assign a GID. Replace `-` with a specific GID if needed. |
| `GROUP_DEL:ltht_qa` | Deletes an empty group. The task fails if the group is still an account's primary group or has supplementary members. |
| `USER_PROVISION:an01:Nguyễn Minh An:ltht2026a:ltht_student:/home/an01:/bin/sh` | Creates an account with a full name, primary group, supplementary group, home directory, and shell. Password authentication is unavailable until a usable password is set. The CSV importer generates this operation. |
| `USER_ADD:lab01:<mat_khau>:ltht2026a:-:/home/lab01:/bin/sh` | Creates an account with a password from the task file. Replace `<mat_khau>` with a test password in a private task file. Use `;` between multiple supplementary groups. |
| `USER_MOD:an01:ADD_GROUP:ltht_qa` | Adds `an01` to a supplementary group. |
| `USER_MOD:an01:PRIMARY_GROUP:ltht_qa` | Sets `ltht_qa` as the primary group for `an01`. |
| `USER_MOD:an01:REMOVE_GROUP:ltht_student` | Removes supplementary membership in `ltht_student`. |
| `USER_MOD:an01:EXPIRE:2030-06-01` | Sets expiration at midnight UTC at the start of the given date. Use `-` to clear the date. |
| `USER_MOD:an01:LOCK:-` and `USER_MOD:an01:UNLOCK:-` | Lock or unlock password authentication. Handle existing sessions separately. |
| `USER_MOD:an01:SHELL:/bin/sh` | Sets the login shell to `/bin/sh`. |
| `USER_MOD:an01:PASSWORD:<mat_khau>` | Changes the password from a private task file. Use `passwd an01` to enter it interactively. |
| `USER_DEL:an01:no` | Deletes the account and keeps its home directory. |
| `USER_DEL:an01:yes` | Deletes the account and home directory if the safety checks pass. |
| `USER_DEL:an01:yes:/var/backups/ltht` | Creates and verifies a home archive, then asks for `yes` in the terminal before deleting. |
| `DIR_PERM:/var/tmp/ltht_roster_demo:an01:ltht2026a:2770` | Creates the directory if needed, sets its owner and group, then applies mode `2770`. |

In `2770`, the last three digits grant read, write, and execute permission to the owner and group and deny access to others. The leading `2` sets the set-group-ID bit, so new entries inherit the group of the directory. Individual file permissions also depend on how the process creates each file.

## What happens during execution

1. `main.sh` checks privileges, acquires the application lock, and starts logging. The parser normalizes the input and reports line numbers for syntax errors.
2. A live run calls the operating system's account utilities. `groupadd` and `groupdel` manage groups. `useradd`, `usermod`, and `userdel` manage accounts. On NetBSD, `pwhash` hashes a supplied password before account creation.
3. Directory tasks run `mkdir -p`, then `chown` to set the owner and group. `chmod` runs last to apply the final permission mode, including special bits.
4. A backup uses `tar` to archive the home directory and verifies the archive before prompting. After `yes`, LTHT refreshes the archive and verifies it again before deleting. After `no`, both the account and the archive remain.

Use `tar -tf /duong/dan/home.tar.gz` to list the archive contents or `gzip -t /duong/dan/home.tar.gz` to test the compressed file. Replace the example path with the path LTHT prints.

## How to read the demo results

| Output | Meaning |
| --- | --- |
| `planned` | Number of tasks planned in a dry run with `-d`. |
| `succeeded` | Number of tasks completed in a live run. |
| `skipped` | Number of tasks bypassed. For example, the account already exists or you answered `no` at a deletion prompt. |
| `failed` | Number of tasks that returned an error. Check the execution log for details. |
| `PASS`, `FAIL`, `SKIP` | Results of individual verification checks. A password authentication check may be skipped when the task only specifies setting a password. |
| `match`, `missing`, `drift` | Audit CSV statuses for values that match, missing items, and mismatches between expected and observed values. |

For a short presentation, say “I import the class roster, preview the plan, and provision the accounts. The audit identifies the exact differences after I move a user to another group. Finally, I verify the user's home backup before confirming deletion of the demo account.”
