# Validation record

## Scope

The implementation was authored on Windows and exercised using Ubuntu 22.04 in
WSL. Account-management commands were replaced by test doubles inside isolated
child shells. No actual NetBSD account mutation or authenticated NetBSD SSH
execution was performed during authoring.

The supplied screenshot establishes the intended NetBSD 10.1 target and working
SSH command; it is not evidence that this new project was executed on that VM.

## Reproduce development validation

**Result recorded on 2 December 2026:** the complete 19-test suite passed in
225.160 seconds on Ubuntu 22.04 / WSL, including syntax checks under dash and
Bash. A preceding targeted sample recheck exceeded the original harness timeout;
the harness was optimized to invoke native awk for ordinary parsing and now
terminates timed-out process groups with SIGTERM so production cleanup can run.
The final complete run reported `Ran 19 tests` and `OK`.

```sh
python3 tests/regression.py
```

The suite checks:

- Syntax under both dash and Bash.
- Full sample dry-run with no account mutation calls or leaked sample password.
- BOM/CRLF, field trimming, leading-zero GIDs and automatic-GID input.
- Full-file rejection before mutations; invalid names, quoted CSV and modes.
- Duplicate groups, conflicting GIDs and occupied GIDs.
- NetBSD and Linux account lifecycles, additive memberships and OS-specific flags.
- Final-state verification after create/delete, lock/unlock and retained-home tasks.
- Detection of a missing SGID bit, numeric ownership/mode checks and chmod order.
- Root checks, foreign-lock preservation and UID/GID 0 guards.
- Running-process and pgrep-error deletion guards.
- Partial Linux password failure and suppression of secret command output.
- Symlink path rejection.
- NetBSD home-path restrictions, including unsafe homes on pre-existing accounts.
- Relative input names beginning with a dash and password modifications on both OS branches.
- Two concurrent runs and SIGTERM cleanup of the lock and private workspace.

## Required real NetBSD validation before submission

On a clean NetBSD VM snapshot, record the OS release, commit ID, script exit
statuses, summary, verifier output and relevant `id` / `getent` / `ls -ld`
evidence. Use the commands in [DEMO_VI.md](DEMO_VI.md). Also exercise SIGINT in a
terminal and confirm that the lock is released after the active child completes.
Review package defaults, `/etc/shells`, real home paths, available GIDs and the
behaviour of `pwd_mkdb` updates on the installed release.

The dry-run model and command doubles cannot establish NSS integration,
filesystem-specific SGID inheritance, actual password authentication, every
signal timing window, or behaviour under another administrator changing the
same accounts. Do not label these boundaries as tested.
