#!/usr/bin/env python3
"""Integration tests with command doubles; never modify real system accounts.

Run on Linux/WSL: python3 tests/regression.py
Production scripts have no test-mode bypass. Shell functions replace OS tools
only inside the child shell created here. Everything written lives in /tmp.
"""
import json
import os
from pathlib import Path
import shutil
import signal
import subprocess
import sys
import tempfile
import time
import unittest


def mock_command(argv):
    root = Path(os.environ["LTHT_TEST_ROOT"])
    state_file = root / "state.json"
    state = json.loads(state_file.read_text())
    name, *args = argv

    def save():
        state_file.write_text(json.dumps(state))

    def passwd(user):
        u = state["users"][user]
        return f'{user}:*:{u["uid"]}:{u["gid"]}::{u["home"]}:{u["shell"]}'

    def group(group_name):
        g = state["groups"][group_name]
        return f'{group_name}:x:{g["gid"]}:{",".join(g["members"])}'

    def option(flag, default=None):
        return args[args.index(flag) + 1] if flag in args else default

    if name == "uname":
        print(state["os"])
    elif name == "getent":
        database, *keys = args
        table = state["groups"] if database == "group" else state["users"]
        names = [k for k in table if not keys or k == keys[0] or
                 str(table[k]["gid" if database == "group" else "uid"]) == keys[0]]
        if keys and not names:
            return 2
        for key in names:
            if database == "group":
                print(group(key))
            elif database == "passwd":
                print(passwd(key))
            elif database == "shadow":
                print(f'{key}:{table[key]["hash"]}:1:0:99999:7:::')
            else:
                return 2
    elif name == "id":
        user = args[-1] if args and not args[-1].startswith("-") else "root"
        if user not in state["users"]:
            return 1
        if "-u" in args:
            print(state["root_id"] if user == "root" else state["users"][user]["uid"])
        else:
            print(f'uid={state["users"][user]["uid"]}({user}) gid={state["users"][user]["gid"]}')
    elif name == "pgrep":
        return state.get("pgrep_status", 1)
    elif name == "awk":
        # Redirect only the protected NetBSD password DB to a private fixture.
        master = root / "master.passwd"
        master.write_text("".join(f'{u}:{v["hash"]}:{v["uid"]}:{v["gid"]}:::::{v["home"]}:{v["shell"]}\n'
                                  for u, v in state["users"].items()))
        args = [str(master) if a == "/etc/master.passwd" else a for a in args]
        return subprocess.run(["/usr/bin/awk", *args]).returncode
    elif name == "stat":
        path = args[-1]
        if path in state["dirs"]:
            d = state["dirs"][path]
            mode = d["mode"]
            if state["os"] == "NetBSD":
                if "%OLp" in args[1]:
                    mode = f'{int(mode, 8) & 0o777:o}'
                else:
                    mode = f'{0o40000 | int(mode, 8):o}'
            print(f'{d["uid"]}|{d["gid"]}|{mode}')
        else:
            return subprocess.run(["/usr/bin/stat", *args]).returncode
    elif name == "chmod":
        mode, path = args
        if path in state["dirs"]:
            state["dirs"][path]["mode"] = mode
            state["calls"].append([name, *args])
            save()
        else:
            return subprocess.run(["/bin/chmod", *args]).returncode
    else:
        # Record real arguments only in the private test fixture, never in logs.
        state["calls"].append([name, *args])
        if name == "groupadd":
            if state.get("delay"):
                (root / "entered").touch()
                time.sleep(state["delay"])
            group_name = args[-1]
            gid = int(option("-g", max(g["gid"] for g in state["groups"].values()) + 1))
            state["groups"][group_name] = {"gid": gid, "members": []}
        elif name == "groupdel":
            del state["groups"][args[-1]]
        elif name == "pwhash":
            secret = sys.stdin.read().strip()
            if state.get("password_failure"):
                print(secret, file=sys.stderr)
                save()
                return 1
            print("$2b$12$MOCK_HASH_" + secret)
        elif name == "useradd":
            user = args[-1]
            home = option("-d")
            state["users"][user] = {
                "uid": max(u["uid"] for u in state["users"].values()) + 1001,
                "gid": state["groups"][option("-g")]["gid"],
                "home": home, "shell": option("-s"), "hash": option("-p", "!")}
            for g in filter(None, option("-G", "").split(",")):
                state["groups"][g]["members"].append(user)
            # Only create homes inside this test directory, never in /home.
            if home.startswith(str(root) + "/"):
                Path(home).mkdir(parents=True)
        elif name == "usermod":
            user = args[-1]
            u = state["users"][user]
            if "-s" in args:
                u["shell"] = option("-s")
            if "-p" in args:
                u["hash"] = option("-p")
            if "-L" in args or option("-C") == "yes":
                prefix = "*LOCKED*" if state["os"] == "NetBSD" else "!"
                if not u["hash"].startswith(prefix):
                    u["hash"] = prefix + u["hash"]
            if "-U" in args or option("-C") == "no":
                prefix = "*LOCKED*" if state["os"] == "NetBSD" else "!"
                if u["hash"].startswith(prefix):
                    u["hash"] = u["hash"][len(prefix):]
            if "-G" in args:
                if state["os"] == "Linux" and "-a" not in args:
                    for g in state["groups"].values():
                        g["members"] = [m for m in g["members"] if m != user]
                for g in option("-G").split(","):
                    if user not in state["groups"][g]["members"]:
                        state["groups"][g]["members"].append(user)
        elif name == "chpasswd":
            user, secret = sys.stdin.read().rstrip("\n").split(":", 1)
            if state.get("password_failure"):
                print(secret, file=sys.stderr)
                save()
                return 1
            state["users"][user]["hash"] = "$MOCK$" + secret
        elif name == "userdel":
            user = args[-1]
            del state["users"][user]
            for g in state["groups"].values():
                g["members"] = [m for m in g["members"] if m != user]
        elif name == "chown":
            owner_group, path = args
            user, g = owner_group.split(":")
            state["dirs"][path] = {"uid": state["users"][user]["uid"],
                                   "gid": state["groups"][g]["gid"], "mode": "0700"}
        else:
            raise AssertionError(f"Unexpected command: {name}")
        save()
    return 0


class IntegrationTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix="ltht-tests-")
        self.root = Path(self.temp.name)
        self.repo = self.root / "repo"
        source = Path(__file__).resolve().parents[1]
        self.repo.mkdir()
        for folder in ("lib", "tests", "examples"):
            shutil.copytree(source / folder, self.repo / folder)
        shutil.copy2(source / "main.sh", self.repo / "main.sh")
        self.state = {
            "os": "NetBSD", "root_id": 0, "calls": [], "dirs": {},
            "users": {"root": {"uid": 0, "gid": 0, "home": "/root", "shell": "/bin/sh", "hash": "*"}},
            "groups": {"root": {"gid": 0, "members": []}}}
        self.save()
        self.env = dict(os.environ, LTHT_TEST_ROOT=str(self.root), LTHT_TEST_SCRIPT=str(Path(__file__).resolve()))
        definitions = []
        for cmd in ("uname", "getent", "id", "pgrep", "stat", "chmod", "groupadd", "groupdel",
                    "pwhash", "useradd", "usermod", "chpasswd", "userdel", "chown"):
            definitions.append(f'{cmd}() {{ /usr/bin/python3 "$LTHT_TEST_SCRIPT" --mock {cmd} "$@"; }}')
        self.prelude = "\n".join(definitions) + '''
awk() {
    case "$*" in
        */etc/master.passwd*) /usr/bin/python3 "$LTHT_TEST_SCRIPT" --mock awk "$@" ;;
        *) /usr/bin/awk "$@" ;;
    esac
}
. "$0"
'''

    def tearDown(self):
        self.temp.cleanup()

    def save(self):
        (self.root / "state.json").write_text(json.dumps(self.state))

    def load(self):
        return json.loads((self.root / "state.json").read_text())

    def run_script(self, text=None, dry=False, verify=False, expected=0):
        taskfile = self.root / "tasks.conf"
        if text is not None:
            taskfile.write_bytes(text.encode())
        script = self.repo / ("tests/verify.sh" if verify else "main.sh")
        args = ["/bin/dash", "-c", self.prelude, str(script), "-f", str(taskfile)]
        if dry:
            args.append("-d")
        process = subprocess.Popen(args, env=self.env, text=True, stdout=subprocess.PIPE,
                                   stderr=subprocess.PIPE, start_new_session=True)
        try:
            stdout, stderr = process.communicate(timeout=90)
        except subprocess.TimeoutExpired:
            # Let production traps clean their own resources before failing a test.
            os.killpg(process.pid, signal.SIGTERM)
            process.communicate(timeout=10)
            raise
        result = subprocess.CompletedProcess(args, process.returncode, stdout, stderr)
        self.assertEqual(result.returncode, expected, result.stdout + result.stderr)
        return result.stdout + result.stderr

    def test_shell_syntax(self):
        for path in [self.repo / "main.sh", *self.repo.glob("lib/*.sh"), self.repo / "tests/verify.sh"]:
            for shell in ("/bin/dash", "/bin/bash"):
                subprocess.run([shell, "-n", str(path)], check=True)

    def test_sample_dry_run_has_no_management_calls(self):
        text = (self.repo / "examples/sample_tasks.conf").read_text()
        output = self.run_script(text, dry=True)
        self.assertIn("Failed:                     0", output)
        self.assertFalse(self.load()["calls"])
        self.assertNotIn("Demo-Hieu-2026!", output)

    def test_crlf_bom_whitespace_and_auto_gid(self):
        self.run_script("\ufeff # comment\r\n\r\n GROUP_ADD , test_a , 0024010 \r\nGROUP_ADD:test_b:-\r\n", dry=True)
        self.assertFalse(self.load()["calls"])

    def test_full_validation_precedes_mutation(self):
        output = self.run_script("GROUP_ADD:test_a:24010\nUSER_ADD:too:few\n", expected=2)
        self.assertIn("Line 2", output)
        self.assertFalse(self.load()["calls"])

    def test_reject_ambiguous_quoted_csv_and_injection(self):
        for text in ('GROUP_ADD,"quoted",24010\n', 'GROUP_ADD:bad$(touch /tmp/nope):24010\n',
                     'DIR_PERM:/tmp/../etc:root:root:2770\n', 'DIR_PERM:/tmp/test:root:root:2888\n'):
            self.run_script(text, expected=2)
            self.assertFalse(self.load()["calls"])

    def test_home_whitespace_rejected_before_useradd(self):
        self.run_script("GROUP_ADD:test_a:24010\nUSER_ADD:test_user:secret:test_a:-:/home/test user:/bin/sh\n", expected=2)
        self.assertFalse(self.load()["calls"])

    def test_existing_unsafe_home_blocks_recursive_delete(self):
        self.state["users"]["test_user"] = {"uid": 1001, "gid": 0,
            "home": "/home/unsafe;command", "shell": "/bin/sh", "hash": "*"}
        self.save()
        self.run_script("USER_DEL:test_user:yes\n", expected=1)
        self.assertFalse(self.load()["calls"])

    def test_relative_input_starting_with_dash(self):
        taskfile = self.root / "-tasks.conf"
        taskfile.write_text("GROUP_ADD:test_a:24010\n")
        for relative in ("main.sh", "tests/verify.sh"):
            result = subprocess.run(["/bin/dash", "-c", self.prelude,
                str(self.repo / relative), "-f", "-tasks.conf"], cwd=self.root,
                env=self.env, text=True, capture_output=True, timeout=30)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def test_password_modification_both_platforms(self):
        secret = "Literal$HOME'!"
        home = self.root / "home" / "test_user"
        text = f"GROUP_ADD:test_a:24010\nUSER_ADD:test_user:initial:test_a:-:{home}:/bin/sh\nUSER_MOD:test_user:PASSWORD:{secret}\nUSER_MOD:test_user:LOCK:-\n"
        for os_name in ("NetBSD", "Linux"):
            self.state = self.load()
            self.state["os"] = os_name
            self.save()
            output = self.run_script(text)
            self.assertNotIn(secret, output)
            self.assertIn("FAIL=0", self.run_script(verify=True))
            self.assertNotIn(secret, (self.repo / "logs/execution.log").read_text())

    def test_gid_collision_and_idempotent_group(self):
        self.run_script("GROUP_ADD:test_a:24010\nGROUP_ADD:test_a:24010\n")
        self.assertEqual(len(self.load()["calls"]), 1)
        self.run_script("GROUP_ADD:test_b:24010\n", expected=1)
        self.run_script("GROUP_ADD:test_a:24011\n", expected=1)

    def lifecycle(self, os_name):
        self.state["os"] = os_name
        self.save()
        home = self.root / "home" / "test_user"
        kept = self.root / "home" / "test_keep"
        directory = self.root / "shared"
        text = f"""GROUP_ADD:test_a:24010
GROUP_ADD,test_b,24011
GROUP_ADD:test_c:24012
GROUP_ADD:test_temp:24013
USER_ADD:test_user:Secret-For-Tests!:test_a:test_b:{home}:/bin/sh
USER_MOD:test_user:ADD_GROUP:test_c
USER_MOD:test_user:LOCK:-
USER_MOD:test_user:UNLOCK:-
USER_MOD:test_user:LOCK:-
DIR_PERM:{directory}:test_user:test_a:2770
USER_ADD:test_remove:Transient-Secret!:test_temp:-:/home/ltht_mock_absent_92735:/bin/sh
USER_ADD:test_keep:Keep-Secret!:test_temp:-:{kept}:/bin/sh
USER_DEL:test_remove:yes
USER_DEL:test_keep:no
GROUP_DEL:test_temp
"""
        output = self.run_script(text)
        self.assertNotIn("Secret-For-Tests!", output)
        output = self.run_script(verify=True)
        self.assertIn("FAIL=0", output)
        self.assertIn("password is locked", output)
        self.assertIn("home directory exists", output)
        self.assertIn("retained", output)
        s = self.load()
        self.assertIn("test_user", s["groups"]["test_b"]["members"])
        self.assertIn("test_user", s["groups"]["test_c"]["members"])
        if os_name == "NetBSD":
            self.assertIn(["userdel", "-p", "no", "-r", "test_remove"], s["calls"])
            self.assertIn(["usermod", "-C", "yes", "test_user"], s["calls"])
        else:
            self.assertIn(["usermod", "-a", "-G", "test_c", "test_user"], s["calls"])
        log = (self.repo / "logs/execution.log").read_text()
        self.assertNotIn("Secret-For-Tests!", log)
        self.assertNotIn("MOCK_HASH", log)
        chmod_index = next(i for i, c in enumerate(s["calls"]) if c == ["chmod", "2770", str(directory)])
        chown_index = next(i for i, c in enumerate(s["calls"]) if c[0] == "chown")
        self.assertLess(chown_index, chmod_index)

    def test_netbsd_lifecycle_and_final_state_verifier(self):
        self.lifecycle("NetBSD")

    def test_linux_lifecycle_and_final_state_verifier(self):
        self.lifecycle("Linux")

    def test_verifier_detects_wrong_mode(self):
        self.lifecycle("NetBSD")
        s = self.load()
        s["dirs"][str(self.root / "shared")]["mode"] = "0770"
        self.state = s
        self.save()
        self.assertIn("FAIL directory", self.run_script(verify=True, expected=1))

    def test_netbsd_special_bits_and_directory_idempotency(self):
        lines = []
        for mode in ("0755", "1777", "2770", "4770", "7777"):
            path = self.root / ("mode_" + mode)
            path.mkdir()
            self.state["dirs"][str(path)] = {"uid": 0, "gid": 0, "mode": mode}
            lines.append(f"DIR_PERM:{path}:root:root:{mode}")
        self.save()
        output = self.run_script("\n".join(lines) + "\n")
        self.assertIn("Skipped:                    5", output)
        self.assertFalse(self.load()["calls"])
        self.assertIn("FAIL=0", self.run_script(verify=True))

    def test_root_and_lock_protection(self):
        self.state["root_id"] = 1000
        self.save()
        self.run_script("GROUP_ADD:test_a:24010\n", dry=True, expected=2)
        self.state["root_id"] = 0
        self.save()
        lock = Path("/tmp/ltht_usermgmt.lock")
        lock.mkdir()
        marker = lock / "external-owner"
        marker.touch()
        try:
            self.run_script("GROUP_ADD:test_a:24010\n", expected=2)
            self.assertTrue(marker.exists())
        finally:
            marker.unlink()
            lock.rmdir()

    def test_no_uid_zero_changes_and_nonempty_group_deletion(self):
        self.run_script("USER_DEL:root:yes\nUSER_MOD:root:LOCK:-\nGROUP_DEL:root\n", expected=1)
        self.assertFalse(self.load()["calls"])
        home = self.root / "home" / "test_user"
        self.run_script(f"GROUP_ADD:test_a:24010\nUSER_ADD:test_user:secret:test_a:-:{home}:/bin/sh\nGROUP_DEL:test_a\n", expected=1)
        self.assertIn("test_a", self.load()["groups"])

    def test_pgrep_errors_block_deletion(self):
        home = self.root / "home" / "test_user"
        self.run_script(f"GROUP_ADD:test_a:24010\nUSER_ADD:test_user:secret:test_a:-:{home}:/bin/sh\n")
        for rc in (0, 2, 3):
            self.state = self.load()
            self.state["pgrep_status"] = rc
            self.save()
            self.run_script("USER_DEL:test_user:no\n", expected=1)
            self.assertIn("test_user", self.load()["users"])

    def test_partial_password_failure_does_not_leak_secret(self):
        self.state["os"] = "Linux"
        self.state["password_failure"] = True
        self.save()
        home = self.root / "home" / "test_user"
        output = self.run_script(f"GROUP_ADD:test_a:24010\nUSER_ADD:test_user:LEAK_SENTINEL!:test_a:-:{home}:/bin/sh\n", expected=1)
        self.assertIn("Partial operation", output)
        self.assertNotIn("LEAK_SENTINEL", output)
        self.assertNotIn("LEAK_SENTINEL", (self.repo / "logs/execution.log").read_text())
        self.assertEqual(self.load()["users"]["test_user"]["hash"], "!")

    def test_symlink_directory_rejected(self):
        real = self.root / "real"
        real.mkdir()
        link = self.root / "link"
        link.symlink_to(real)
        self.run_script(f"DIR_PERM:{link}/child:root:root:2770\n", expected=1)
        self.assertFalse((real / "child").exists())

    def test_concurrent_run_and_sigterm_cleanup(self):
        self.state["delay"] = 15
        self.save()
        taskfile = self.root / "tasks.conf"
        taskfile.write_text("GROUP_ADD:test_a:24010\n")
        args = ["/bin/dash", "-c", self.prelude, str(self.repo / "main.sh"), "-f", str(taskfile)]
        process = subprocess.Popen(args, env=self.env, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                                   text=True, start_new_session=True)
        try:
            deadline = time.monotonic() + 15
            while not (self.root / "entered").exists() and time.monotonic() < deadline:
                time.sleep(0.05)
            self.assertTrue((self.root / "entered").exists())
            self.run_script(dry=True, expected=2)
            os.killpg(process.pid, signal.SIGTERM)
            out, err = process.communicate(timeout=10)
            self.assertEqual(process.returncode, 143, out + err)
            self.assertFalse(Path("/tmp/ltht_usermgmt.lock").exists())
            self.assertFalse(list(Path("/tmp").glob("ltht_usermgmt.??????????")))
        finally:
            if process.poll() is None:
                os.killpg(process.pid, signal.SIGKILL)
                process.communicate()


if __name__ == "__main__":
    if len(sys.argv) > 1 and sys.argv[1] == "--mock":
        sys.exit(mock_command(sys.argv[2:]))
    if os.name != "posix" or not Path("/bin/dash").exists():
        sys.exit("Run these isolated tests inside Linux/WSL with dash and Python 3.")
    if Path("/tmp/ltht_usermgmt.lock").exists():
        sys.exit("A lock is already present. Inspect it before running regression tests.")
    unittest.main(verbosity=2)
