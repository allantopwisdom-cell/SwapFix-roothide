#!/usr/bin/env python3
"""Offline checks only. Never import the original daemon or execute its entry point."""
import ast
import hashlib
import io
import math
import os
import pathlib
import plistlib
import subprocess
import sys
import tarfile
import tempfile
import unittest
from unittest import mock
from prepare_py2 import BASE, PANEL, DAEMON, HELPERS, patch_source


def member_map(path, part):
    raw = subprocess.check_output(['dpkg-deb', part, str(path)])
    with tarfile.open(fileobj=io.BytesIO(raw), mode='r:') as tar:
        return {m.name: (m.type, m.mode, m.uid, m.gid, m.uname, m.gname, m.mtime,
                         tar.extractfile(m).read() if m.isfile() else m.linkname) for m in tar}


def verify_pair(old, new):
    assert hashlib.sha256(old.read_bytes()).hexdigest() == BASE
    a, b = [member_map(p, '--fsys-tarfile') for p in (old, new)]
    assert a.keys() == b.keys()
    assert all(a[k][:-1] == b[k][:-1] for k in a)
    assert {k for k in a if a[k] != b[k]} == {DAEMON}
    panel = './var/jb/Library/PreferenceBundles/SwapFix.bundle/SwapFix'
    assert hashlib.sha256(b[panel][-1]).hexdigest() == PANEL
    c, d = [member_map(p, '--ctrl-tarfile') for p in (old, new)]
    assert c.keys() == d.keys()
    assert all(c[k][:-1] == d[k][:-1] for k in c)
    assert {k for k in c if c[k] != d[k]} == {'./control'}
    assert c['./control'][-1].replace(b'Version: 1.1.0~py1', b'Version: 1.1.0~py2') == d['./control'][-1]
    old_text, new_text = [m[DAEMON][-1].decode() for m in (a,b)]
    assert patch_source(old_text) == new_text
    before, after = [ast.parse(s) for s in (old_text,new_text)]
    classes = lambda t: {n.name: ast.dump(n) for n in t.body if isinstance(n,ast.ClassDef)}
    assert classes(before) == classes(after)
    compile(new_text,'swapfixd.py','exec')
    print('PASS: payload paths/ownership/mode unchanged; only daemon and control version changed; kernel classes unchanged.')
    return new_text


class Offline(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.TemporaryDirectory()
        self.addCleanup(self.dir.cleanup)
        self.path = pathlib.Path(self.dir.name) / 'prefs.plist'
        self.ns = dict(os=os, math=math, PREFS_PATH=str(self.path), log=lambda x: None,
                       sysctl_str=lambda name: {'hw.machine':'iPhone15,3','kern.osversion':'20F66'}[name])
        exec(compile(HELPERS,'isolated-helpers','exec'),self.ns)
        if SOURCE:
            # Only selected pure configuration functions, not daemon main or kernel classes.
            tree = ast.parse(SOURCE)
            funcs = [n for n in tree.body if isinstance(n,ast.FunctionDef) and n.name in ('load_prefs','apply_enabled','set_enabled','run_apply','protect_tick','main')]
            exec(compile(ast.Module(body=funcs,type_ignores=[]),'selected-functions','exec'),self.ns)

    def put(self, obj):
        self.path.write_bytes(plistlib.dumps(obj))

    def test_missing(self):
        self.assertEqual(self.ns['_read_prefs_strict'](), {})

    def test_numeric_strings(self):
        for value in ('0.625','1','2','3','4',2.0,2):
            self.put({'swap_gb':value,'swap_all_apps':True,'protect_bids':['example.app'],'unknown':'kept'})
            self.assertEqual(self.ns['_read_prefs_strict']()['swap_gb'],value)
            self.assertEqual(self.ns['_read_prefs_strict']()['unknown'],'kept')

    def test_invalid(self):
        for obj in ([], {'enable_apply':'false'}, {'enable_apply':1}, {'swap_gb':'nan'}, {'swap_gb':'bad'}, {'protect_bids':'app'}, {'protect_bids':[1]}):
            self.put(obj)
            with self.assertRaises((ValueError,TypeError)):
                self.ns['_read_prefs_strict']()

    def test_broken_xml(self):
        self.path.write_bytes(b'<plist><dict><key>enable_apply</key><false/><key>swap_all_apps</key><true/>')
        with self.assertRaises(Exception): self.ns['_read_prefs_strict']()
        if SOURCE:
            self.assertEqual(self.ns['load_prefs'](),{})
            old = self.path.read_bytes()
            self.assertFalse(self.ns['set_enabled'](False))
            self.assertEqual(self.path.read_bytes(),old)

    def test_atomic_and_mode(self):
        self.put({'unknown':42})
        self.path.chmod(0o640)
        self.ns['_atomic_file'](str(self.path),plistlib.dumps({'unknown':43}))
        self.assertEqual(plistlib.loads(self.path.read_bytes()),{'unknown':43})
        self.assertEqual(self.path.stat().st_mode & 0o777,0o640)
        self.assertEqual(list(self.path.parent.glob('.swapfix-*')),[])

    def test_atomic_failure(self):
        self.put({'unknown':42})
        old = self.path.read_bytes()
        with mock.patch('os.replace',side_effect=OSError('synthetic failure')):
            with self.assertRaises(OSError): self.ns['_atomic_file'](str(self.path),b'new')
        self.assertEqual(self.path.read_bytes(),old)
        self.assertEqual(list(self.path.parent.glob('.swapfix-*')),[])

    def test_private_status(self):
        p = self.path.parent/'status.json'
        self.ns['_atomic_file'](str(p),b'{"ok":true}',private=True)
        self.assertEqual(p.read_bytes(),b'{"ok":true}')
        self.assertEqual(p.stat().st_mode & 0o777,0o600)

    def test_symlink(self):
        target = self.path.parent/'target'
        target.write_bytes(b'unchanged')
        self.path.symlink_to(target)
        with self.assertRaises(OSError): self.ns['_read_prefs_strict']()
        with self.assertRaises(ValueError): self.ns['_atomic_file'](str(self.path),b'changed')
        self.assertEqual(target.read_bytes(),b'unchanged')

    def test_target(self):
        self.assertTrue(self.ns['target_device_ok']())
        self.ns['sysctl_str'] = lambda name: 'other'
        self.assertFalse(self.ns['target_device_ok']())
        if SOURCE:
            # Kernel class absent from namespace; proves early return without invoking it.
            self.assertFalse(self.ns['run_apply'](False))

    def test_existing_gate(self):
        if not SOURCE: self.skipTest('requires local baseline/candidate')
        for value in ('true',1,False,None,[],{}): self.assertFalse(self.ns['apply_enabled']({'enable_apply':value}))
        self.assertTrue(self.ns['apply_enabled']({'enable_apply':True}))
        self.ns['protect_tick'](lambda *a: self.fail('unexpected system call'), {'enable_apply':False,'protect_bids':['app']})
        self.put({'swap_gb':'2','protect_bids':['app'],'unknown':'keep'})
        self.assertTrue(self.ns['set_enabled'](False))
        self.assertEqual(plistlib.loads(self.path.read_bytes()),{'swap_gb':'2','protect_bids':['app'],'unknown':'keep','enable_apply':False})


SOURCE = None
if __name__ == '__main__':
    if len(sys.argv) == 3:
        SOURCE = verify_pair(pathlib.Path(sys.argv[1]),pathlib.Path(sys.argv[2]))
        del sys.argv[1:]
    unittest.main(verbosity=2)
