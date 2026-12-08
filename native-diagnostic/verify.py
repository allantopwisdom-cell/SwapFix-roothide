import sys,subprocess,tarfile,io,struct
p=sys.argv[1]
def run(*args): return subprocess.check_output(args)
assert run('dpkg-deb','-f',p,'Package').strip()==b'com.swapfix.nativeprobe'
assert run('dpkg-deb','-f',p,'Version').strip()==b'1.2.0~native-rc1'
assert run('dpkg-deb','-f',p,'Architecture').strip()==b'iphoneos-arm64e'
assert b'python' not in run('dpkg-deb','-f',p,'Depends').lower()
def archive(flag):
    return tarfile.open(fileobj=io.BytesIO(run('dpkg-deb',flag,p)),mode='r:')
with archive('--ctrl-tarfile') as t:
    assert not any(m.name.split('/')[-1] in {'postinst','preinst','prerm','postrm'} for m in t)
with archive('--fsys-tarfile') as t:
    files=[m for m in t if m.isfile()]
    assert len(files)==1, [m.name for m in files]
    assert files[0].name.removeprefix('./') == 'usr/local/bin/swapfix-native-probe',files[0].name
    assert files[0].mode & 0o111
    b=t.extractfile(files[0]).read()
    assert b[:4]==bytes.fromhex('cafebabe')
    n=struct.unpack_from('>I',b,4)[0]
    archs={(struct.unpack_from('>II',b,8+20*i)[0],struct.unpack_from('>II',b,8+20*i)[1]&0xffffff) for i in range(n)}
    assert (0x100000c,0) in archs and (0x100000c,2) in archs,archs
    for marker in (b'--verify-ui',b'--observe',b'--worker',b'--worker-fixture',b'--worker-file-fixture',b'--acceptance',b'1.2.0~native-rc1'):
        assert marker in b, marker
    for forbidden in (b'kwrite32',b'kwrite64',b'jbclient_initialize_primitives',b'memorystatus_control',b'libjailbreak.dylib'):
        assert forbidden not in b,forbidden
print('PASS: independent read-only package; no maintainer scripts, no Python dependency; arm64 and arm64e')
