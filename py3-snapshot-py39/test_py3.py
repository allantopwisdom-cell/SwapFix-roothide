import itertools
import json
from pathlib import Path
import plistlib
import subprocess
import sys
import unittest
from unittest.mock import patch
from py3_check import CAPACITIES, LIMIT, Snapshot, parse_config, report, ConfigError

def plist(p, fmt=plistlib.FMT_XML):
    return plistlib.dumps(p, fmt=fmt)

class Tests(unittest.TestCase):
    def test_matrix(self):
        for cap, switch, mask, fmt in itertools.product(CAPACITIES.values(), (True, False), range(16), (plistlib.FMT_XML, plistlib.FMT_BINARY)):
            bids = [f'example.fixture.{i}' for i in range(4) if mask & (1<<i)]
            v, rc = report(plist(dict(swap_gb=cap, swap_all_apps=switch, protect_bids=bids), fmt))
            self.assertEqual(rc, 0)
            self.assertEqual(v['requested']['capacityGiB'], cap)
            self.assertIs(v['requested']['swapAllAppsRequested'], switch)
            self.assertEqual(v['requested']['protectedAppCount'], len(bids))
            self.assertFalse(v['policyApplied'])
    def test_numeric_and_decimal_string(self):
        for x in (2, 2.0, '2.0', '0.625'):
            self.assertIn(parse_config(plist({'swap_gb':x}))['capacityGiB'], ('2','0.625'))
    def test_invalid_capacity(self):
        for x in (True, False, '', ' 2', '2e0', '1.5', 0, -1, 5, float('inf'), float('nan'), [], {}):
            with self.assertRaises(ConfigError): parse_config(plist({'swap_gb':x}))
    def test_boolean_types(self):
        for k, x in itertools.product(('swap_all_apps','enable_apply','patch_vm_config'), ('true', 'false', 0, 1, [])):
            with self.assertRaises(ConfigError): parse_config(plist({k:x}))
    def test_missing_capacity_is_marked(self):
        p=parse_config(plist({})); self.assertEqual(p['capacityGiB'],'2'); self.assertFalse(p['capacityPresent'])
    def test_legacy_flags_do_not_apply(self):
        v, rc=report(plist({'enable_apply':True,'patch_vm_config':True,'swap_all_apps':True})); self.assertEqual(rc,0)
        self.assertTrue(v['requested']['legacyEnableRequested']); self.assertFalse(v['policyApplied']); self.assertFalse(v['policySupported'])
    def test_protected_list(self):
        for v in ('a', [1], [''], [' '], {}):
            with self.assertRaises(ConfigError): parse_config(plist({'protect_bids':v}))
    def test_duplicate_and_privacy(self):
        v, _=report(plist({'protect_bids':['example.fixture.a','example.fixture.a','example.fixture.b']})); self.assertEqual(v['requested']['protectedAppCount'],2)
        self.assertEqual(v['requested']['duplicateAppCount'],1); self.assertNotIn('example.fixture',json.dumps(v))
    def test_malformed(self):
        for b in (b'', b'<plist><dict>', b'x'*(LIMIT+1), plist([])):
            v, rc=report(b); self.assertEqual(rc,2); self.assertFalse(v['configValid']); self.assertNotIn('requested',v)
    def test_snapshot(self):
        s=Snapshot(); root=s.root
        try:
            self.assertEqual(root.stat().st_mode & 0o777,0o700)
            for i in range(40):
                v,_=report(plist({'swap_gb':'2' if i%2 else '3'})); s.write(v)
            saved=json.loads((root/'snapshot.json').read_bytes())
            self.assertEqual(saved['schemaVersion'],1)
            self.assertEqual(saved['status'],v)
            self.assertEqual(len(saved['events']),32)
            self.assertEqual({p.name for p in root.iterdir()},{'snapshot.json'})
        finally: s.close()
        self.assertFalse(root.exists())
    def test_atomic_failure(self):
        s=Snapshot()
        try:
            v,_=report(plist({'swap_gb':'2'})); s.write(v); old=(s.root/'snapshot.json').read_bytes(); history=list(s.events)
            v2,_=report(plist({'swap_gb':'3'}))
            with patch('py3_check.os.replace',side_effect=OSError('fixture')):
                with self.assertRaises(OSError): s.write(v2)
            self.assertEqual((s.root/'snapshot.json').read_bytes(),old)
            self.assertEqual(list(s.events),history)
            s.write(v2)
            saved=json.loads((s.root/'snapshot.json').read_bytes())
            self.assertEqual(saved['status'],v2)
            self.assertEqual(len(saved['events']),len(history)+1)
            self.assertFalse(list(s.root.glob('.pending-*')))
        finally: s.close()
    def test_fsync_failure(self):
        s=Snapshot()
        try:
            v,_=report(plist({'swap_gb':'2'})); s.write(v)
            old=(s.root/'snapshot.json').read_bytes(); history=list(s.events)
            bad,_=report(b'bad')
            with patch('py3_check.os.fsync',side_effect=OSError('fixture')):
                with self.assertRaises(OSError): s.write(bad)
            self.assertEqual((s.root/'snapshot.json').read_bytes(),old)
            self.assertEqual(list(s.events),history)
            self.assertFalse(list(s.root.glob('.pending-*')))
        finally: s.close()
    def test_first_snapshot_failure(self):
        s=Snapshot()
        try:
            v,_=report(plist({}))
            with patch('py3_check.os.replace',side_effect=OSError('fixture')):
                with self.assertRaises(OSError): s.write(v)
            self.assertFalse(list(s.root.iterdir()))
            self.assertEqual(list(s.events),[])
        finally: s.close()
    def test_cli(self):
        script=str(Path(__file__).with_name('py3_check.py'))
        for b, expected in ((plist({'swap_gb':'4'}),0),(b'bad',2)):
            r=subprocess.run([sys.executable,script],input=b,capture_output=True,timeout=5)
            self.assertEqual(r.returncode,expected); self.assertFalse(json.loads(r.stdout)['policyApplied'])
    def test_cli_snapshot(self):
        script=str(Path(__file__).with_name('py3_check.py'))
        r=subprocess.run([sys.executable,script,'--snapshot'],input=plist({'swap_gb':'4'}),capture_output=True,timeout=5)
        self.assertEqual(r.returncode,0); v=json.loads(r.stdout); root=Path(v.pop('snapshotDirectory'))
        try: self.assertEqual(json.loads((root/'snapshot.json').read_bytes())['status'],v)
        finally:
            import shutil
            shutil.rmtree(root)
    def test_unknown_key_ignored(self):
        v,_=report(plist({'swap_gb':'1','unknown':'fixture'})); self.assertNotIn('unknown',json.dumps(v))

if __name__=='__main__': unittest.main(verbosity=2)
