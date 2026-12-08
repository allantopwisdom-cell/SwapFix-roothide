"""Integration: actual XML/binary plist bytes through frozen native parser and shared C state machine."""
import base64
import json
import pathlib
import plistlib
import signal
import subprocess
import sys
import tempfile
import unittest

BIN = str(pathlib.Path(sys.argv.pop(1)).resolve())

def frame(data):
    return "plist " + base64.b64encode(data).decode("ascii") + "\n"

def prefs(cap="2", fmt=plistlib.FMT_XML, **kw):
    return frame(plistlib.dumps({"swap_gb": cap, **kw}, fmt=fmt))

class Integration(unittest.TestCase):
    def run_case(self, events, expected=0):
        p = subprocess.run([BIN, "--simulate-plist"], input=events, text=True,
                           capture_output=True, timeout=15)
        self.assertEqual(p.returncode, expected, p.stderr)
        rows = [json.loads(x) for x in p.stdout.splitlines()]
        self.assertEqual([x["sequence"] for x in rows], list(range(len(rows))))
        self.assertEqual(rows[0]["state"], "starting")
        self.assertEqual([x["state"] for x in rows[-2:]], ["stopping", "stopped"])
        self.assertTrue(all(x["synthetic"] and not x["policyApplied"] and not x["automaticService"] for x in rows))
        return rows

    def test_xml_and_binary(self):
        r = self.run_case(prefs() + prefs(2, plistlib.FMT_BINARY) + "stop\n")
        self.assertEqual([x["state"] for x in r[1:-2]], ["ready", "steady"])

    def test_fault_and_recovery(self):
        r = self.run_case(prefs() + frame(b"<plist><dict>") + "missing\n" + prefs("3", plistlib.FMT_BINARY) + "stop\n")
        self.assertEqual([x["state"] for x in r[1:-2]], ["ready", "degraded", "degraded", "recovered"])
        self.assertEqual([x["consecutiveFailures"] for x in r[1:-2]], [0, 1, 2, 0])

    def test_missing_stored_capacity(self):
        r = self.run_case(frame(plistlib.dumps({"enable_apply": True})) + "stop\n", 4)
        self.assertEqual(r[-1]["reason"], "unresolved_failure")

    def test_invalid_types(self):
        for event in (prefs(True), prefs("1.5"), prefs("NaN"), prefs("2", enable_apply="true"),
                      prefs("2", protect_bids=[1]), frame(plistlib.dumps([]))):
            with self.subTest(event=event[:20]):
                r = self.run_case(event + "stop\n", 4)
                self.assertEqual(r[1]["state"], "degraded")

    def test_all_capacities_and_legacy_flag(self):
        r = self.run_case("".join(prefs(v, enable_apply=True, protect_bids=["fixture.app"]) for v in ("0.625","1","2","3","4")) + "stop\n")
        self.assertEqual([x["state"] for x in r[1:-2]], ["ready"] + ["configuration_changed"] * 4)
        self.assertTrue(all(not x["policyApplied"] for x in r))

    def test_framing_errors(self):
        for event in ("plist !invalid!\n", "unknown\n", "plist YQ=="):
            with self.subTest(event=event):
                r = self.run_case(event, 2)
                self.assertEqual(r[-1]["reason"], "invalid_event")

    def test_temp_file_source_unchanged(self):
        with tempfile.TemporaryDirectory() as root:
            path = pathlib.Path(root) / "fixture.plist"
            data = plistlib.dumps({"swap_gb":"2","enable_apply":True})
            path.write_bytes(data)
            self.run_case(frame(path.read_bytes()) + "stop\n")
            self.assertEqual(path.read_bytes(), data)

    def test_signal(self):
        for sig in (signal.SIGINT, signal.SIGTERM):
            with self.subTest(sig=sig):
                p = subprocess.Popen([BIN,"--simulate-plist"], stdin=subprocess.PIPE,
                                     stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
                try:
                    self.assertEqual(json.loads(p.stdout.readline())["state"], "starting")
                    p.stdin.write(prefs())
                    p.stdin.flush()
                    self.assertEqual(json.loads(p.stdout.readline())["state"], "ready")
                    p.send_signal(sig)
                    p.wait(timeout=5)
                    out, err = p.communicate(timeout=5)
                    self.assertEqual(p.returncode, 128 + int(sig), err)
                    self.assertEqual(json.loads(out.splitlines()[-1])["reason"], "signal")
                finally:
                    if p.poll() is None:
                        p.kill()
                        p.communicate(timeout=5)

    def test_semantic_changes_and_identity_replacement(self):
        r = self.run_case(prefs("2", protect_bids=["a","b","a"]) +
            prefs(2, plistlib.FMT_BINARY, protect_bids=["b","a"]) +
            prefs(2, protect_bids=["a","c"]) +
            prefs(2, protect_bids=["a","c"], patch_vm_config=True) + "stop\n")
        self.assertEqual([x["state"] for x in r[1:-2]], ["ready","steady","configuration_changed","configuration_changed"])
        self.assertEqual([x["configurationRevision"] for x in r[1:-2]], [1,1,2,3])
        self.assertEqual(r[-1]["configurationChanges"], 2)
        self.assertTrue(all(set(x) == {"state","sequence","consecutiveFailures","reason","configurationRevision","configurationChanges","synthetic","policyApplied","automaticService"} for x in r))

    def test_change_across_fault(self):
        r = self.run_case(prefs("2") + "missing\n" + prefs("3") + "stop\n")
        self.assertEqual(r[3]["state"], "recovered")
        self.assertEqual(r[3]["reason"], "fixture_changed")
        self.assertEqual(r[-1]["configurationChanges"], 1)

    def test_unknown_keys_ignored_and_flag_change(self):
        r = self.run_case(prefs("2", unknown="x") + prefs("2", unknown="y") +
            prefs("2", enable_apply=True) + "stop\n")
        self.assertEqual([x["state"] for x in r[1:-2]], ["ready","steady","configuration_changed"])
        self.assertTrue(all(not x["policyApplied"] for x in r))

    def test_state_persistence(self):
        p = subprocess.run([BIN,"--simulate-plist-state"], input=prefs()+prefs("3")+"stop\n",
                           text=True, capture_output=True, timeout=15)
        self.assertEqual(p.returncode,0,p.stderr)
        rows=[json.loads(x) for x in p.stdout.splitlines()]
        s=rows[-1]
        self.assertEqual(s["event"],"state_lab_summary")
        self.assertEqual(s["stateWrites"],len(rows)-1)
        self.assertTrue(s["lastStateVerified"] and s["temporaryDirectoryRemoved"])
        self.assertEqual(rows[-2]["state"],"stopped")
        self.assertEqual(rows[-2]["configurationChanges"],1)

    def test_state_write_failure(self):
        p = subprocess.run([BIN,"--simulate-plist-state-failure"], input=prefs()+prefs("3")+"stop\n",
                           text=True, capture_output=True, timeout=15)
        self.assertEqual(p.returncode,1,p.stderr)
        rows=[json.loads(x) for x in p.stdout.splitlines()]
        s=rows[-1]
        self.assertEqual(s["stateWrites"],2)
        self.assertEqual(s["modelExit"],1)
        self.assertTrue(s["lastStateVerified"] and s["temporaryDirectoryRemoved"] and s["injectedFailure"])
        self.assertEqual(rows[-2]["state"],"ready")

    def test_checkpoint_across_processes(self):
        r = self.run_case(prefs()+prefs("3")+"stop\n")
        with tempfile.TemporaryDirectory() as root:
            file=pathlib.Path(root)/"checkpoint.json"
            file.write_text(json.dumps(r[-1]))
            p=subprocess.run([BIN,"--inspect-checkpoint"],input=file.read_text(),text=True,capture_output=True,timeout=5)
            self.assertEqual(p.returncode,0,p.stderr)
            v=json.loads(p.stdout)
            self.assertTrue(v["priorCheckpointVerified"])
            self.assertEqual(v["priorRevision"],2)
            self.assertFalse(v["activeStateRestored"] or v["policyApplied"])
            fresh=self.run_case(prefs()+"stop\n")
            self.assertEqual(fresh[-1]["configurationRevision"],1)

    def test_checkpoint_invalid(self):
        r=self.run_case(prefs()+"stop\n")[-1]
        for payload in (dict(r, policyApplied=True),dict(r, sequence=True),dict(r, configurationChanges=3),dict(r,state="ready"),{}):
            p=subprocess.run([BIN,"--inspect-checkpoint"],input=json.dumps(payload),text=True,capture_output=True,timeout=5)
            self.assertEqual(p.returncode,2)

    def test_sink_failure_diagnostic(self):
        p=subprocess.run([BIN,"--simulate-plist-state-failure"],input=prefs()+prefs("3")+"stop\n",text=True,capture_output=True,timeout=5)
        self.assertEqual(p.returncode,1)
        self.assertIn("status_sink_failed sequence=2",p.stderr)

if __name__ == "__main__":
    unittest.main(verbosity=2)
