"""Host-only subprocess tests. No launchctl, device paths, or system writes."""
import json
import signal
import shutil
import tempfile
import subprocess
import sys
import unittest
from pathlib import Path

BIN = str(Path(sys.argv.pop(1)).resolve())

class Lifecycle(unittest.TestCase):
    def run_model(self, events, expected=0):
        p = subprocess.run([BIN, '--simulate'], input=events, text=True, capture_output=True, timeout=5)
        self.assertEqual(p.returncode, expected, p.stderr)
        rows = [json.loads(line) for line in p.stdout.splitlines()]
        self.assertEqual([x['sequence'] for x in rows], list(range(len(rows))))
        self.assertEqual(rows[0]['state'], 'starting')
        self.assertEqual([x['state'] for x in rows[-2:]], ['stopping', 'stopped'])
        self.assertTrue(all(x['synthetic'] and not x['policyApplied'] and not x['automaticService'] for x in rows))
        return rows

    def test_normal(self):
        r = self.run_model('valid\nvalid\nstop\n')
        self.assertEqual([x['state'] for x in r[1:-2]], ['ready', 'steady'])
        self.assertEqual(r[-1]['reason'], 'requested')

    def test_recovery(self):
        r = self.run_model('valid\ninvalid\nmissing\nvalid\nstop\n')
        self.assertEqual([x['state'] for x in r[1:-2]], ['ready', 'degraded', 'degraded', 'recovered'])
        self.assertEqual([x['consecutiveFailures'] for x in r[1:-2]], [0, 1, 2, 0])

    def test_unresolved(self):
        r = self.run_model('missing\nstop\n', 4)
        self.assertEqual(r[-1]['reason'], 'unresolved_failure')

    def test_restart(self):
        self.run_model('invalid\nstop\n', 4)
        r = self.run_model('valid\nstop\n')
        self.assertEqual(r[1]['state'], 'ready')
        self.assertEqual(r[1]['consecutiveFailures'], 0)

    def test_invalid_event(self):
        r = self.run_model('unknown\n', 2)
        self.assertEqual(r[-1]['reason'], 'invalid_event')

    def test_eof(self):
        r = self.run_model('valid\n')
        self.assertEqual(r[-1]['reason'], 'eof')

    def test_no_sample(self):
        self.assertEqual(self.run_model("stop\n", 4)[-1]["reason"], "no_valid_sample")
        self.assertEqual(self.run_model("valid", 2)[-1]["reason"], "invalid_event")

    def test_limit(self):
        r = self.run_model('valid\n' * 101, 4)
        self.assertEqual(r[-1]['reason'], 'sample_limit')
        self.assertEqual(len(r), 103)

    def test_simulated_uninstall(self):
        with tempfile.TemporaryDirectory(prefix="swapfix-host-lab-") as root:
            root = Path(root)
            other = root / "unrelated.txt"
            other.write_text("preserve")
            owned = root / "service-model"
            shutil.copy2(BIN, owned)
            p = subprocess.run([str(owned), "--simulate"], input="valid\nstop\n",
                               text=True, capture_output=True, timeout=5)
            self.assertEqual(p.returncode, 0)
            owned.unlink()
            self.assertFalse(owned.exists())
            self.assertEqual(other.read_text(), "preserve")

    def test_signal(self):
        for sig in (signal.SIGINT, signal.SIGTERM):
            with self.subTest(sig=sig):
                p = subprocess.Popen([BIN, '--simulate'], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
                try:
                    first = json.loads(p.stdout.readline())
                    self.assertEqual(first['state'], 'starting')
                    p.send_signal(sig)
                    p.wait(timeout=5)  # keep stdin open until the process stops
                    out, err = p.communicate(timeout=5)
                    rows = [json.loads(line) for line in out.splitlines()]
                    self.assertEqual(p.returncode, 128 + int(sig), err)
                    self.assertEqual(rows[-1]['reason'], 'signal')
                    self.assertEqual(rows[-1]['state'], 'stopped')
                finally:
                    if p.poll() is None:
                        p.kill()
                        p.communicate(timeout=5)

    def test_idle_deadline(self):
        p = subprocess.Popen([BIN, '--simulate'], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
        try:
            self.assertEqual(json.loads(p.stdout.readline())['state'], 'starting')
            p.wait(timeout=6)
            out, err = p.communicate(timeout=2)
            self.assertEqual(p.returncode, 4, err)
            self.assertEqual(json.loads(out.splitlines()[-1])['reason'], 'fixture_deadline')
        finally:
            if p.poll() is None:
                p.kill()
                p.communicate(timeout=2)

    def test_closed_output(self):
        p = subprocess.Popen([BIN, '--simulate'], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
        try:
            self.assertEqual(json.loads(p.stdout.readline())['state'], 'starting')
            p.stdout.close()
            p.stdin.write('valid\n')
            p.stdin.flush()
            p.wait(timeout=5)
            self.assertEqual(p.returncode, 1)
            self.assertIn('status_output_failed', p.stderr.read())
        finally:
            if p.poll() is None:
                p.kill()
                p.wait(timeout=2)
            p.stdin.close()
            p.stderr.close()

if __name__ == '__main__':
    unittest.main(verbosity=2)
