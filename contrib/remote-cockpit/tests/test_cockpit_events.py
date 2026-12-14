"""Host event log, wait and run: python3 -m unittest discover -s contrib/remote-cockpit/tests"""
import json
import os
import shutil
import signal
import subprocess
import sys
import tempfile
import time
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from test_cockpit_tree import load  # noqa: E402

EVENTD_GRACE = 3  # more than one eventd tick
START = "# ---------------------------------------------------------------- events --"
END = "# ------------------------------------------------------------ end events --"


def events_ns(cache):
    """The REMOTE events block on its own, with CACHE pointed at a temp dir."""
    src = load().REMOTE
    block = src[src.index(START):src.index(END)]
    import argparse, datetime, fcntl, re, shlex  # noqa: E401
    ns = {"argparse": argparse, "datetime": datetime, "fcntl": fcntl, "json": json, "os": os, "re": re,
          "shlex": shlex, "subprocess": subprocess, "sys": sys, "time": time,
          "CACHE": cache, "HOME": cache, "UTF8_ENV": dict(os.environ)}
    exec(block, ns)
    return ns


class Pure(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.ns = events_ns(self.tmp.name)

    def tearDown(self):
        self.tmp.cleanup()

    def test_snapshot_prefers_exit_then_agent_then_running(self):
        snap = self.ns["build_snapshot"](
            {"a": "working", "b": "waiting", "c": "done"}, {"b": "permission"},
            {"a": {"run": "1", "exit": "7"}, "d": {"run": "1"}, "e": {"run": "1", "exit": "x"}},
            {"a", "b", "c", "d", "e", "plain"})
        self.assertEqual(snap["a"], {"state": "exited", "code": 7})
        self.assertEqual(snap["b"], {"state": "waiting", "why": "permission"})
        self.assertEqual(snap["c"], {"state": "done"})
        self.assertEqual(snap["d"], {"state": "running"})
        self.assertEqual(snap["e"], {"state": "exited", "code": 1})
        self.assertNotIn("plain", snap)

    def test_snapshot_drops_dead_sessions(self):
        self.assertEqual(self.ns["build_snapshot"]({"gone": "working"}, {}, {}, set()), {})

    def test_diff_reports_changes_and_gone_once(self):
        diff = self.ns["diff_snapshot"]
        prev = {"a": {"state": "working"}, "b": {"state": "idle"}, "c": {"state": "done"}}
        cur = {"a": {"state": "waiting", "why": "permission"}, "b": {"state": "idle"}, "n": {"state": "running"}}
        self.assertEqual(diff(prev, cur), [
            {"session": "a", "from": "working", "to": "waiting", "why": "permission"},
            {"session": "c", "from": "done", "to": "gone"},
            {"session": "n", "from": None, "to": "running"},
        ])
        self.assertEqual(diff(cur, cur), [])

    def test_wait_hit_codes(self):
        hit = self.ns["wait_hit"]
        self.assertEqual(hit({"state": "done"}, "any"), 0)
        self.assertEqual(hit({"state": "waiting"}, "any"), 2)
        self.assertIsNone(hit({"state": "waiting"}, "done"))
        self.assertIsNone(hit({"state": "working"}, "any"))
        self.assertIsNone(hit({"state": "done"}, "exit"))
        self.assertEqual(hit({"state": "exited", "code": 7}, "done"), 7)
        self.assertEqual(hit({"state": "exited", "code": 300}, "any"), 255)
        self.assertEqual(hit({"state": "gone"}, "waiting"), 3)

    def test_log_seq_survives_restart_and_rotation(self):
        path = os.path.join(self.tmp.name, "ev.jsonl")
        log = self.ns["EventLog"](path, max_bytes=200)
        for i in range(10):
            log.append({"session": "s%d" % (i % 2), "to": "working"})
        again = self.ns["EventLog"](path, max_bytes=200)
        self.assertEqual(again.seq, 10)
        self.assertTrue(os.path.exists(path + ".1"))
        seqs = [e["seq"] for e in self.ns["read_events"](0, None, path)]
        self.assertEqual(seqs, sorted(seqs))
        self.assertEqual(seqs[-1], 10)
        self.assertEqual({e["session"] for e in self.ns["read_events"](7, "s1", path)}, {"s1"})

    def test_wait_returns_current_state_unless_new(self):
        snap = os.path.join(self.tmp.name, "state.json")
        path = os.path.join(self.tmp.name, "ev.jsonl")
        self.ns["write_json_atomic"](snap, {"seq": 0, "sessions": {"s": {"state": "waiting", "why": "permission"}}})
        wait = self.ns["wait_session"]
        rc, st = wait("s", "any", 5, False, snap, path, exists=lambda s: True)
        self.assertEqual((rc, st["why"]), (2, "permission"))
        t = time.time()
        rc, st = wait("s", "any", 0.5, True, snap, path, exists=lambda s: True)
        self.assertEqual((rc, st["state"]), (124, "timeout"))
        self.assertGreaterEqual(time.time() - t, 0.4)

    def test_wait_follows_new_events(self):
        snap = os.path.join(self.tmp.name, "state.json")
        path = os.path.join(self.tmp.name, "ev.jsonl")
        log = self.ns["EventLog"](path)
        log.append({"session": "s", "from": None, "to": "working"})
        self.ns["write_json_atomic"](snap, {"seq": log.seq, "sessions": {"s": {"state": "working"}}})

        def later():
            time.sleep(0.4)
            log.append({"session": "other", "from": "working", "to": "done"})
            log.append({"session": "s", "from": "working", "to": "done"})
        import threading
        threading.Thread(target=later).start()
        rc, st = self.ns["wait_session"]("s", "done", 5, False, snap, path, exists=lambda s: True)
        self.assertEqual((rc, st["state"], st["seq"]), (0, "done", 3))

    def test_wait_on_missing_session_is_gone(self):
        rc, st = self.ns["wait_session"]("nope", "any", 5, False, os.path.join(self.tmp.name, "x"),
                                         os.path.join(self.tmp.name, "y"), exists=lambda s: False)
        self.assertEqual((rc, st["state"]), (3, "gone"))

    def test_run_script_keeps_exit_code_and_quotes(self):
        s = self.ns["run_script"](["sh", "-c", "echo 'hi there'; exit 7"])
        self.assertIn("@cockpit_run 1", s)
        self.assertIn("""'echo '"'"'hi there'"'"'; exit 7'""", s)
        self.assertIn('@cockpit_exit "$rc"', s)


class SplitHost(unittest.TestCase):
    def test_host_flag_anywhere_rest_untouched(self):
        ck = load()
        self.assertEqual(ck.split_host(["fix-1", "--host", "dev03", "--new"]), ("dev03", ["fix-1", "--new"]))
        self.assertEqual(ck.split_host(["--host=dev04", "x"]), ("dev04", ["x"]))
        self.assertEqual(ck.split_host(["--name", "t", "--", "grep", "--host", "y"]),
                         (ck.DEFAULT_HOST, ["--name", "t", "--", "grep", "--host", "y"]))


@unittest.skipUnless(shutil.which("tmux"), "needs tmux")
class EndToEnd(unittest.TestCase):
    """The host script as a file, against a private tmux server and HOME."""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        home = Path(self.tmp.name)
        (home / "tmux").mkdir()
        self.env = dict(os.environ, HOME=str(home), TMUX_TMPDIR=str(home / "tmux"), SHELL="/bin/sh")
        self.env.pop("TMUX", None)
        self.env.pop("COCKPIT_SSH", None)
        self.script = home / "host.py"
        self.script.write_text(load().REMOTE)
        self.cache = home / ".cache" / "cmux-cockpit"

    def tearDown(self):
        snap = self.cache / "state.json"
        try:
            os.kill(json.loads(snap.read_text())["pid"], signal.SIGTERM)
        except (OSError, ValueError, KeyError):
            pass
        subprocess.run(["tmux", "kill-server"], env=self.env, capture_output=True)
        self.tmp.cleanup()

    def host(self, *args, timeout=30):
        return subprocess.run([sys.executable, str(self.script), *args], env=self.env, capture_output=True,
                              text=True, stdin=subprocess.DEVNULL, timeout=timeout)

    def test_run_then_wait_returns_the_commands_exit_code(self):
        r = self.host("run", "--name", "t1", "--", "sh", "-c", "sleep 1; echo hello-from-t1; exit 7")
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertEqual(json.loads(r.stdout)["session"], "t1")
        self.assertTrue((self.cache / "cockpit-host.py").exists())
        self.assertIn("cmux-cockpit host shim", (Path(self.env["HOME"]) / ".local/bin/cockpit").read_text())
        w = self.host("wait", "t1", "--timeout", "20")
        self.assertEqual(w.returncode, 7, w.stdout + w.stderr)
        self.assertEqual(json.loads(w.stdout)["state"], "exited")
        self.assertIn("hello-from-t1", self.host("capture", "t1").stdout)
        evs = [json.loads(l) for l in self.host("events", "--session", "t1").stdout.splitlines()]
        self.assertEqual([e["to"] for e in evs][-1], "exited")
        self.assertEqual(self.host("run", "--name", "t1", "--", "true").returncode, 1)  # name taken

    def test_eventd_started_over_ssh_outlives_the_call(self):
        env = dict(self.env, COCKPIT_SSH="1")  # what host verbs called from the Mac carry
        # stdin stays open, as ssh keeps it; the call must end on its own.
        p = subprocess.Popen([sys.executable, str(self.script), "ensure-eventd"], env=env, stdin=subprocess.PIPE,
                             stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
        self.assertEqual(p.wait(timeout=30), 0, p.stderr.read())
        self.assertEqual(json.loads(p.stdout.read()), {"started": True})
        p.stdin.close()
        p.stdout.close()
        p.stderr.close()
        snap = self.cache / "state.json"
        for _ in range(40):
            if snap.exists():
                break
            time.sleep(0.25)
        time.sleep(EVENTD_GRACE)
        pid = json.loads(snap.read_text())["pid"]
        os.kill(pid, 0)  # still alive after its stdin hit EOF

    def test_send_and_wait_on_a_gone_session(self):
        self.assertEqual(self.host("run", "--name", "t2", "--", "sh", "-c", "read x; exit $x").returncode, 0)
        time.sleep(0.5)
        self.assertEqual(self.host("send", "t2", "5", "--enter").returncode, 0)
        self.assertEqual(self.host("wait", "t2", "--until", "exit", "--timeout", "20").returncode, 5)
        subprocess.run(["tmux", "kill-session", "-t", "=t2"], env=self.env)
        self.assertEqual(self.host("wait", "t2", "--new", "--timeout", "20").returncode, 3)
        self.assertEqual(self.host("wait", "never-was", "--timeout", "5").returncode, 3)


if __name__ == "__main__":
    unittest.main()
