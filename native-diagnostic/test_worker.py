#!/usr/bin/env python3
"""Host-only tests of the actual child-process lifecycle, on synthetic in-memory data."""
import json
import signal
import subprocess
import sys
from pathlib import Path

binary = str(Path(sys.argv[1]).resolve())

def parse(output):
    return [json.loads(line) for line in output.splitlines() if line.strip()]

def common(rows):
    assert rows[0]["event"] == "worker_started", rows
    assert rows[-1]["event"] == "worker_stopped", rows
    assert all(r.get("syntheticFixture") is True for r in rows), rows
    assert rows[-1]["automaticService"] is False
    assert rows[-1]["kernelWritePerformed"] is False
    assert rows[-1]["policyVerified"] is False

r = subprocess.run([binary, "--worker-fixture"], capture_output=True, text=True, timeout=15)
rows = parse(r.stdout)
common(rows)
assert r.returncode == 4, (r.returncode, r.stderr)
assert [x["event"] for x in rows[1:-1]] == [
    "ready", "steady", "configuration_changed", "degraded", "recovered", "steady"
], rows
s = rows[-1]
assert s["sampled"] == 6 and s["readableSamples"] == 5 and s["failedSamples"] == 1, s
assert s["recoveries"] == 1 and s["normalizedSummaryChanges"] == 1 and s["fileRevisionChanges"] == 1, s
assert s["workerExitCode"] == 4 and s["stopReason"] == "completed", s
print("PASS fixture: normal completion, change, failure and recovery")

for sig in (signal.SIGINT, signal.SIGTERM):
    p = subprocess.Popen([binary, "--worker-fixture"], stdout=subprocess.PIPE,
                         stderr=subprocess.PIPE, text=True)
    try:
        # Wait for first flushed sample, after signal handlers have been installed.
        start = p.stdout.readline()
        sample = p.stdout.readline()
        assert json.loads(start)["event"] == "worker_started"
        assert json.loads(sample)["event"] == "ready"
        p.send_signal(sig)
        rest, err = p.communicate(timeout=5)
        rows = parse(start + sample + rest)
        common(rows)
        assert p.returncode == 128 + int(sig), (p.returncode, err)
        assert rows[-1]["stopReason"] == "signal" and rows[-1]["stopSignal"] == int(sig), rows
        assert rows[-1]["sampled"] < 6, rows
        print(f"PASS fixture: graceful {sig.name} shutdown")
    finally:
        if p.poll() is None:
            p.kill()
            p.communicate(timeout=5)


# Actual filesystem mutation is confined to a program-created temporary directory.
# The two separate failures are malformed plist and missing file.
for run in range(2):
    r = subprocess.run([binary, "--worker-file-fixture"], capture_output=True, text=True, timeout=15)
    rows = parse(r.stdout)
    assert rows[-1] == {"event": "fixture_cleanup", "syntheticFixture": True,
                        "temporaryDirectoryRemoved": True}, rows
    common(rows[:-1])
    assert r.returncode == 4, (r.returncode, r.stderr)
    assert [x["event"] for x in rows[1:-2]] == [
        "ready", "steady", "configuration_changed", "degraded",
        "unavailable", "recovered", "steady"
    ], rows
    assert rows[4]["configurationIssue"] == "invalid_plist", rows
    assert rows[5]["configurationIssue"] == "no_readable_file", rows
    s = rows[-2]
    assert s["sampled"] == 7 and s["readableSamples"] == 5 and s["failedSamples"] == 2, s
    assert s["recoveries"] == 1 and s["normalizedSummaryChanges"] == 1, s
    assert s["fileRevisionChanges"] == 1 and s["fixtureKind"] == "temporary_file", s
    print(f"PASS file fixture: real read/change/corruption/removal/recovery/cleanup run {run+1}")

for sig in (signal.SIGINT, signal.SIGTERM):
    p = subprocess.Popen([binary, "--worker-file-fixture"], stdout=subprocess.PIPE,
                         stderr=subprocess.PIPE, text=True)
    try:
        start = p.stdout.readline()
        sample = p.stdout.readline()
        assert json.loads(start)["event"] == "worker_started"
        assert json.loads(sample)["event"] == "ready"
        p.send_signal(sig)
        rest, err = p.communicate(timeout=5)
        rows = parse(start + sample + rest)
        common(rows[:-1])
        assert p.returncode == 128 + int(sig), (p.returncode, err)
        assert rows[-2]["stopSignal"] == int(sig)
        assert rows[-1]["event"] == "fixture_cleanup" and rows[-1]["temporaryDirectoryRemoved"], rows
        print(f"PASS file fixture: graceful {sig.name} and cleanup")
    finally:
        if p.poll() is None:
            p.kill()
            p.communicate(timeout=5)


# Host is not the target iPhone. The consolidated command must fail the target
# gate, with neither worker nor fixture started, and preserve explicit scope.
r = subprocess.run([binary, "--acceptance", "2", "1"], capture_output=True, text=True, timeout=15)
s = json.loads(r.stdout)
assert r.returncode == 3 and s["acceptanceExitCode"] == 3, (r.returncode,s)
assert s["selfTestPassed"] and not s["readOnlyIntegrationPassed"], s
assert s["liveWorkerExit"] == -1 and s["temporaryFixtureExit"] == -1, s
assert not s["kernelWritePerformed"] and not s["policyVerified"] and not s["fullNativeReplacement"], s
print("PASS acceptance: non-target early stop")
