"""Build independent configuration audit data package; no device actions."""
import hashlib
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

BASE = Path(__file__).resolve().parent
PKG = 'com.swapfix.configaudit.ios'
VERSION = '0.3.2~rc1'
ARCH = 'iphoneos-arm64e'
PREFIX = 'var/jb/usr/share/swapfix-config-audit-ios'
SOURCE_HASH = '4c33b80efecac3408cbcfd5a654aae794c77b73fe865ad65634ae62c3c3ccafa'
TEST_HASH = 'ea5c214bcbab34f23f5f93cd23f2e730e30563ec2d5274ae0e8b17792529c04d'
NAMES = ('py3_check.py', 'example.plist', 'README.txt')

def build(out, version=VERSION):
    out = Path(out).resolve()
    for name, expected in [('py3_check.py', SOURCE_HASH), ('test_py3.py', TEST_HASH)]:
        if hashlib.sha256((BASE/name).read_bytes()).hexdigest() != expected:
            raise ValueError('unexpected source hash: '+name)
    with tempfile.TemporaryDirectory(prefix='sf-ios-build-') as td:
        root = Path(td)/'pkg'
        ctl = root/'DEBIAN'; ctl.mkdir(parents=True)
        payload = root/PREFIX; payload.mkdir(parents=True)
        (ctl/'control').write_text(f'Package: {PKG}\nVersion: {version}\nArchitecture: {ARCH}\nMaintainer: SwapFix Configuration Audit Lab\nDepends: firmware (>= 16.0), python3 (>= 3.9)\nSection: Utilities\nPriority: optional\nDescription: Independent iOS plist configuration audit (manual use)\n No automatic service, system memory policy or original SwapFix replacement.\n', encoding='utf-8')
        for name, source in [('py3_check.py','py3_check.py'),('example.plist','example.plist'),('README.txt','PACKAGE-SCOPE.txt')]:
            shutil.copyfile(BASE/source, payload/name)
        (ctl/'md5sums').write_text(''.join(f'{hashlib.md5((payload/name).read_bytes()).hexdigest()}  {PREFIX}/{name}\n' for name in sorted(NAMES)),encoding='ascii')
        for p in root.rglob('*'):
            p.chmod(0o755 if p.is_dir() else 0o644)
        epoch = 1796774400
        for p in [root, *root.rglob('*')]:
            os.utime(p, (epoch, epoch))
        env = dict(os.environ, SOURCE_DATE_EPOCH=str(epoch))
        subprocess.run(['dpkg-deb','--root-owner-group','-Zgzip','--build',str(root),str(out)],check=True,env=env)
    return out

if __name__=='__main__':
    build(sys.argv[1])
