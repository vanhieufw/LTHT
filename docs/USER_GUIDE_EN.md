# LTHT User Guide for NetBSD

LTHT reads a task file and applies changes to accounts, groups, and directory permissions in the order listed. This guide uses NetBSD 10.1 and the sample files shipped with the project. [Vietnamese version](HUONG_DAN_SU_DUNG_VI.md)

## 1. Open LTHT on NetBSD

Sign in to the virtual machine with your NetBSD account. Switch to `root` before running tasks that change the system.

```sh
su -
id -u
uname -sr
```

`id -u` should print `0`. If Git is installed and you need a root-controlled copy of LTHT, clone the repository into `/root`.

```sh
cd /root
git clone https://github.com/vanhieufw/LTHT.git
cd LTHT
```

If you already have a Git checkout in `/root/LTHT`, open it and run `git pull --ff-only` to update it. Run the remaining commands from the directory containing `main.sh`. The README also explains how to download the source through `ftp` if Git is unavailable. [Installation options](../README.md)

## 2. Run the demonstration

```sh
sh examples/demo.sh
```

The demo creates two temporary accounts with unique names and walks through four steps.

1. Import a CSV roster, preview the task plan, create the accounts, and verify the result.
2. Audit the accounts, groups, and directory permissions. The initial state matches the roster and directory task file.
3. Change one account's primary group, remove its supplementary group membership, and set an expiration date. The audit shows two differences from the original roster.
4. Back up a home directory and demonstrate both deletion choices. Type `no` at the first prompt to keep the account. At the second prompt, review the verified backup path and type `yes` to delete the demo account.

The NetBSD test run ended with `Demo exit: 0`. Verification after the group changes reported `PASS=21 FAIL=0 SKIP=0`. The demo removes the temporary accounts, groups, and home directories it created. The `Results` directory shown on screen holds `audit-match.csv`, `audit-drift.csv`, the logs, and the two backup archives.

## 3. Import a class or team roster

Save the Excel sheet as a UTF-8 CSV with four columns. [Sample roster](../examples/roster.csv)

| Column | Meaning | Example |
| --- | --- | --- |
| `username` | A unique login name, up to 16 bytes on NetBSD 10.1 | `an01` |
| `full_name` | The person's full name, up to 128 UTF-8 bytes | `Nguyễn Minh An` |
| `class` | The primary group name | `ltht2026a` |
| `role` | An optional supplementary group name | `ltht_student` |

The importer accepts comma-separated and semicolon-separated CSV files. Full names can include Vietnamese characters and spaces. Leave commas, colons, pipes, double quotes, and line breaks out of full names because LTHT stores them in the Unix GECOS field. User and group names can contain lowercase ASCII letters, digits, underscores, and hyphens. They must start with a letter or an underscore.

```sh
umask 077
sh import-roster.sh -f examples/roster.csv > roster-tasks.conf &&
    sh main.sh -f roster-tasks.conf -d
```

Review the plan. After confirming the roster is correct and the summary shows `failed=0`, apply the plan and verify the result.

```sh
sh main.sh -f roster-tasks.conf && sh tests/verify.sh -f roster-tasks.conf
```

Replace `examples/roster.csv` with your file when working with a real roster. The importer puts group creation before user creation. LTHT skips existing users. New accounts need an administrator to set a usable password, for example with `passwd an01` on NetBSD.

## 4. Change groups or set an account expiration date

After importing the sample roster, save these lines as `changes.conf`.

```text
GROUP_ADD:ltht_qa:-
USER_MOD:an01:PRIMARY_GROUP:ltht_qa
USER_MOD:an01:REMOVE_GROUP:ltht_student
USER_MOD:an01:EXPIRE:2030-06-01
```

```sh
sh main.sh -f changes.conf -d
sh main.sh -f changes.conf && sh tests/verify.sh -f changes.conf
```

Choose a different primary group before removing membership in the current primary group. `REMOVE_GROUP` removes explicit supplementary membership. Use `USER_MOD:an01:EXPIRE:-` to clear the expiration date.

## 5. Export a CSV audit report

After the sample account and group exist, create the example directory using the permissions task file. For an account-only audit, run `audit.sh` with just the roster argument. [Sample directory task](../examples/expected_dirs.conf)

```sh
sh main.sh -f examples/expected_dirs.conf
sh audit.sh -f examples/roster.csv -p examples/expected_dirs.conf > audit.csv
```

Open `audit.csv` as UTF-8. Filter the `status` column by `missing` to find missing items or by `drift` to find mismatches. If you changed the account's group in the previous step, the audit shows the differences from the original roster. The exit codes for `audit.sh` are `0` for a match, `1` for missing items or mismatches, and `2` for an input or system lookup error.

## 6. Back up a home directory before deleting an account

This example uses the sample account `an01`. Confirm the account name before running it. Use a root-controlled backup directory outside the home you plan to delete.

```sh
install -d -m 700 /var/backups/ltht
printf '%s\n' 'USER_DEL:an01:yes:/var/backups/ltht' > remove.conf
sh main.sh -f remove.conf -d
sh main.sh -f remove.conf
```

Read the `home.tar.gz` path printed in the terminal. Type `yes` to proceed with deletion. Type `no` to keep both the account and the archive. Run this operation on a local home directory after stopping processes and services that write to it. The command reference explains how to inspect and test the archive. [Command reference](COMMAND_REFERENCE_EN.md)
