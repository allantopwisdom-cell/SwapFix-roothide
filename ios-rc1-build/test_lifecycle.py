"""Isolated Linux package test. Does not use device or host package database."""
import hashlib, io, json, os, pathlib, subprocess, sys, tarfile, tempfile, unittest
from build_deb import build, PKG, VERSION, ARCH, PREFIX, NAMES, BASE
P=pathlib.Path

def call(args, **kw):
    return subprocess.run([str(x) for x in args],capture_output=True,timeout=30,**kw)

def members(deb, opt):
    with tarfile.open(fileobj=io.BytesIO(call(['dpkg-deb',opt,deb],check=True).stdout)) as t:
        return {x.name.removeprefix('./'):(x,t.extractfile(x).read() if x.isfile() else b'') for x in t.getmembers() if not x.isdir()}

class Lifecycle(unittest.TestCase):
    def test_isolated(self):
        with tempfile.TemporaryDirectory(prefix='sf-ios-dpkg-lab-') as td:
            p=P(td); root=p/'root'; db=root/'var/lib/dpkg'; db.mkdir(parents=True)
            (db/'status').touch(); (db/'updates').mkdir()
            def dpkg(*args, ok=True):
                r=call(['dpkg','--root='+str(root),'--admindir='+str(db),'--log='+str(p/'dpkg.log'),*args])
                if ok: self.assertEqual(r.returncode,0,r.stderr.decode())
                else: self.assertNotEqual(r.returncode,0)
                return r
            def check(s): print('PASS',s,flush=True)
            def status(): return (db/'status').read_text()
            def installed(): return root/PREFIX/'py3_check.py'
            new=P(os.environ['SWAPFIX_IOS_TEST_DEB']).resolve()
            old=build(p/'previous-fixture.deb','0.3.2~rc0')
            for deb in (old,new):
                ctl=members(deb,'--ctrl-tarfile'); data=members(deb,'--fsys-tarfile')
                self.assertEqual(set(ctl),{'control','md5sums'})
                self.assertEqual(set(data),{PREFIX+'/'+name for name in NAMES})
                self.assertTrue(all(x.isfile() and x.mode==0o644 for x,_ in data.values()))
                self.assertTrue(all(x.isfile() and x.mode==0o644 for x,_ in ctl.values()))
                for n, src in [('py3_check.py','py3_check.py'),('example.plist','example.plist'),('README.txt','PACKAGE-SCOPE.txt')]:
                    self.assertEqual(data[PREFIX+'/'+n][1],(BASE/src).read_bytes())
                for line in ctl['md5sums'][1].decode().splitlines():
                    md5,name=line.split(); self.assertEqual(md5,hashlib.md5(data[name][1]).hexdigest())
                for key,value in [('Architecture',ARCH),('Package',PKG)]:
                    self.assertEqual(call(['dpkg-deb','-f',deb,key],check=True).stdout.decode().strip(),value)
            check('archive allowlist and checksums')
            dpkg('--add-architecture',ARCH)
            check('private database architecture')
            def fixture(name,version,files=None):
                d=p/('fixture-'+name); (d/'DEBIAN').mkdir(parents=True)
                (d/'DEBIAN/control').write_text(f'Package: {name}\nVersion: {version}\nArchitecture: {ARCH}\nMaintainer: Isolated fixture\nDescription: Metadata or inert sentinel only\n')
                for path,value in (files or {}).items():
                    f=d/path; f.parent.mkdir(parents=True,exist_ok=True); f.write_bytes(value)
                out=p/(name+'.deb'); call(['dpkg-deb','--root-owner-group','-Zgzip','--build',d,out],check=True); return out
            legacy='var/jb/usr/local/share/swapfix-legacy-fixture.txt'
            dpkg('--install',fixture('com.gavin.swapfix','1.1.0~py1',{legacy:b'inert legacy sentinel'}))
            pref=root/'var/mobile/Library/Preferences/com.gavin.swapfix.plist'; pref.parent.mkdir(parents=True); pref.write_bytes(b'private fixture, not real preferences')
            dpkg('--unpack',old); dpkg('--configure',PKG,ok=False)
            self.assertIn('Status: install ok unpacked',status()); check('missing dependencies reject configuration')
            dpkg('--install',fixture('firmware','16.5')); dpkg('--configure',PKG,ok=False)
            check('firmware alone insufficient')
            dpkg('--install',fixture('python3','3.9.9')); dpkg('--configure',PKG)
            self.assertEqual(installed().read_bytes(),(BASE/'py3_check.py').read_bytes()); self.assertIn('Version: 0.3.2~rc0',status()); check('isolated install')
            dpkg('--install',new); self.assertIn('Version: '+VERSION,status()); check('synthetic version upgrade')
            r=call([sys.executable,installed()],input=(BASE/'example.plist').read_bytes()); self.assertEqual(r.returncode,0); v=json.loads(r.stdout)
            self.assertTrue(v['configValid']); self.assertFalse(v['policyApplied']); self.assertFalse(v['automaticService']); check('installed checker valid input')
            r=call([sys.executable,installed()],input=b'bad'); self.assertEqual(r.returncode,2); self.assertFalse(json.loads(r.stdout)['configValid']); check('malformed input returns 2')
            dpkg('--install',new); self.assertEqual(installed().read_bytes(),(BASE/'py3_check.py').read_bytes()); check('same-version reinstall')
            verify=dpkg('--verify',PKG); self.assertEqual(verify.stdout.strip(),b''); check('installed checksum verification')
            owned=dpkg('--listfiles',PKG).stdout.decode().splitlines(); self.assertTrue(all('/'+PREFIX+'/'+x in owned for x in NAMES)); check('package ownership')
            dpkg('--remove',PKG); self.assertTrue(all(not (root/PREFIX/x).exists() for x in NAMES)); check('remove owned files')
            dpkg('--purge',PKG); self.assertNotIn('Package: '+PKG+'\n',status()); check('purge database record')
            self.assertEqual((root/legacy).read_bytes(),b'inert legacy sentinel'); self.assertEqual(pref.read_bytes(),b'private fixture, not real preferences'); self.assertIn('Package: com.gavin.swapfix\n',status()); self.assertIn('Package: python3\n',status()); check('legacy fixture, preferences and dependencies unchanged')
            dpkg('--install',new); dpkg('--purge',PKG); self.assertFalse(installed().exists()); check('fresh reinstall and purge')
        self.assertFalse(p.exists()); check('private root and database cleaned')

if __name__=='__main__': unittest.main(verbosity=2)
