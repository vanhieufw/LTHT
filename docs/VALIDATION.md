# Validation record

## Scope

The implementation was authored on Windows and initially exercised using Ubuntu
22.04 in WSL with account-management test doubles. It was subsequently published
and installed through authenticated SSH on the user's real NetBSD 10.1 VM. The
native execution and verification results are recorded below.

The supplied screenshot established the intended target; the native results
below were obtained from commands executed on that VM, independently of the
screenshot and development command doubles.

## Real NetBSD installation and results

Deployment date: **2 December 2026** (user timezone Asia/Bangkok). The guest clock
was behind and its captured logs were dated 27 November; it was not changed.

- GitHub: `https://github.com/vanhieufw/LTHT`, branch `main`.
- Native OS: NetBSD 10.1, GENERIC kernel.
- User source checkout: `/home/nguyenvanhieu/LTHT`.
- Root-controlled checkout: `/root/projects/LTHT`.
- Pre-install VirtualBox snapshot: `LTHT-before-install-20261202`.
- Shell syntax checks passed under native `/bin/sh`.
- First dry-run: 22 processed, 21 planned, 1 skipped, 0 failed; exit `0`.
- Real sample execution: 22 processed, 21 succeeded, 1 skipped, 0 failed; exit `0`.
- Final verifier: **PASS=45 FAIL=0 SKIP=5**; exit `0`.
- Application lock was absent after completion.

The initial execution used commit `eec992c`. Native verification exposed an
incorrect assumption in the stat test double: NetBSD `%OLp` excludes special
permission bits. Consequently, the initial verifier reported two false failures
for correctly configured 1777/2770 directories. Commit `6ffe783` reads full octal
`%Op` and retains its last four permission digits, including special bits.
Native verification then passed all 45 checked postconditions. The regression
double was corrected to model NetBSD's actual stat output and a special-bit /
directory-idempotency regression was added.
[NetBSD stat(1)](https://man.netbsd.org/NetBSD-10.1/stat.1) documents the numeric
middle and low subfields separately.

Additional native access probes confirmed that `ltht_bach` could append to a
group-writable file created by `ltht_hieu` under the team directory; its group
was `ltht_dev`. Under the 1777 dropbox, `ltht_bach` could not delete a file owned
by `ltht_hieu` (`Operation not permitted`, exit `1`). The owner then removed
both probe files successfully. These probes did not test password authentication.

Native reports are retained in the installed checkout under ignored paths:
`logs/netbsd-dryrun.txt`, `logs/netbsd-execution.txt`, `logs/netbsd-verify.txt`
and `logs/execution.log`. Login credentials are not stored in the repository.

## Reproduce development validation

**Result recorded on 2 December 2026:** the complete 19-test suite passed in
225.160 seconds on Ubuntu 22.04 / WSL, including syntax checks under dash and
Bash. A preceding targeted sample recheck exceeded the original harness timeout;
the harness was optimized to invoke native awk for ordinary parsing and now
terminates timed-out process groups with SIGTERM so production cleanup can run.
The final complete run reported `Ran 19 tests` and `OK`.

After the native stat correction, five focused regressions passed in 146.031
seconds: NetBSD special bits/directory idempotency, both platform lifecycles,
wrong-mode detection, and shell syntax. The suite now contains 20 test methods;
the post-fix run was this focused set, not a new complete 20-test run.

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

## Additional validation before the defense

For a fresh end-to-end demonstration, use a clean VM snapshot and record the OS release, commit ID, script exit
statuses, summary, verifier output and relevant `id` / `getent` / `ls -ld`
evidence. Use the commands in [DEMO_VI.md](DEMO_VI.md). Also exercise SIGINT in a
terminal and confirm that the lock is released after the active child completes.
Review package defaults, `/etc/shells`, real home paths, available GIDs and the
behaviour of `pwd_mkdb` updates on the installed release.

The dry-run model and command doubles cannot establish NSS integration or native
filesystem semantics. The native checks above cover the tested local account
workflow and access probes; they do not establish password authentication,
every signal timing window, or behaviour under another administrator changing
the same accounts. Do not label these boundaries as tested.
