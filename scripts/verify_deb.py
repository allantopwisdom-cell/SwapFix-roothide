#!/usr/bin/env python3
"""校验最终 deb：ar 成员、control 关键字段、载荷清单、Mach-O 切片。

用 dpkg-deb --ctrl-tarfile / --fsys-tarfile 提取（与 data 压缩格式无关，
本构建使用 xz），避免手工解 ar/xz。要求 macOS runner 已 brew install dpkg。
"""
import io
import plistlib
import hashlib
import sys
import struct
import tarfile
import subprocess


def run(*args):
    p = subprocess.run(args, stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=240)
    assert p.returncode == 0, '%s failed: %s' % (args[0], p.stderr.decode(errors='replace'))
    return p.stdout


def untar(blob):
    entries = {}
    with tarfile.open(fileobj=io.BytesIO(blob), mode='r:') as t:
        for m in t.getmembers():
            assert m.uid==m.gid==0 and '..' not in m.name.split('/') and not m.name.startswith('/')
            if m.isdir():
                continue
            assert m.isfile() and m.name not in entries and not m.mode & 0o6022, m.name
            if m.name.split('/')[-1] in ('postinst','prerm','swapfixd','SwapFix'):
                assert m.mode & 0o111, m.name
            f = t.extractfile(m)
            entries[m.name] = f.read() if f else b''
    return entries


def macho_slices(blob):
    if len(blob) < 4:
        raise AssertionError('not a Mach-O (too short)')
    magic = struct.unpack('<I', blob[:4])[0]
    if magic == 0xBEBAFECA:  # FAT: 文件字节序 CA FE BA BE，小端读为 BE BA FE CA
        n = struct.unpack('>I', blob[4:8])[0]
        # fat_arch 各字段均为大端序
        return [(struct.unpack('>I', blob[8 + i * 20:12 + i * 20])[0],
                 struct.unpack('>I', blob[12 + i * 20:16 + i * 20])[0] & 0xFFFFFF) for i in range(n)]
    if magic == 0xFEEDFACF:  # thin MH_MAGIC_64（小端）
        return [(struct.unpack('<I', blob[4:8])[0], struct.unpack('<I', blob[8:12])[0] & 0xFFFFFF)]
    raise AssertionError('not a Mach-O (magic 0x%x)' % magic)


def check_code(blob, kind):
    assert set(macho_slices(blob))=={(0x100000C,0),(0x100000C,2)}
    for index in range(2):
        off,length=struct.unpack_from('>II',blob,16+index*20)
        image=blob[off:off+length]
        assert len(image)==length
        magic,cpu,sub,filetype,count=struct.unpack_from('<5I',image)
        assert magic==0xfeedfacf and filetype==kind and (cpu,sub&0xffffff)==macho_slices(blob)[index]
        pos=32
        sig=ios=False
        for _ in range(count):
            cmd,size=struct.unpack_from('<II',image,pos)
            assert size>=8 and pos+size<=length
            if cmd==0x32:
                platform,minimum=struct.unpack_from('<II',image,pos+8)
                assert platform==2 and minimum==0x100500, hex(minimum)
                ios=True
            if cmd==0x1d:
                start,total=struct.unpack_from('<II',image,pos+8)
                assert start+total<=length
                m,sl,n=struct.unpack_from('>III',image,start)
                assert m==0xfade0cc0 and sl<=total
                for j in range(n):
                    slot,at=struct.unpack_from('>II',image,start+12+j*8)
                    if slot!=0: continue
                    cd=start+at
                    fields=struct.unpack_from('>9I4B',image,cd)
                    assert fields[0]==0xfade0c02
                    loc,nslots,limit=fields[4],fields[7],fields[8]
                    hlen,algo,_,shift=fields[9:]
                    digest={1:hashlib.sha1,2:hashlib.sha256,3:hashlib.sha256,4:hashlib.sha384}[algo]
                    assert 0<shift<20 and limit==start and hlen and nslots==(limit+(1<<shift)-1)>>shift
                    for k in range(nslots):
                        page=image[k<<shift:min((k+1)<<shift,limit)]
                        addr=cd+loc+k*hlen
                        assert digest(page).digest()[:hlen]==image[addr:addr+hlen]
                    sig=True
            pos+=size
        assert sig and ios
        assert not any(token in image for token in (b'kwrite',b'kreadbuf',b'libjailbreak'))
        print('code pages verified',kind,sub&0xffffff,nslots)

def main():
    path = sys.argv[1]
    control = untar(run('dpkg-deb', '--ctrl-tarfile', path))
    control_norm = {k.lstrip('./'): v for k, v in control.items()}
    ctrl = control.get('./control') or control.get('control')
    assert ctrl, 'no control file'
    text = ctrl.decode('utf-8', 'replace')
    fields = {}
    for line in text.splitlines():
        if ': ' in line:
            k, v = line.split(': ', 1)
            fields[k] = v.strip()
    assert fields.get('Version')=='0.7.1~rh10'
    assert fields.get('Package') == 'com.swapfix.rh071', fields.get('Package')
    assert fields.get('Architecture') == 'iphoneos-arm64e', fields.get('Architecture')
    assert 'preferenceloader' in fields.get('Depends', ''), fields.get('Depends')
    print('control OK:', fields.get('Package'), fields.get('Version'))

    data = untar(run('dpkg-deb', '--fsys-tarfile', path))
    names = set(n.lstrip('./') for n in data)
    data_norm = {k.lstrip('./'): v for k, v in data.items()}
    expect = {
        'usr/local/bin/swapfixd',
        'Library/PreferenceBundles/SwapFix.bundle/SwapFix',
        'Library/PreferenceBundles/SwapFix.bundle/Info.plist',
        'Library/PreferenceLoader/Preferences/SwapFix.plist',
        'Library/LaunchDaemons/com.swapfix.rh071d.plist',
    }
    for e in expect:
        assert e in names, 'missing payload: ' + e
    for m in ('postinst', 'prerm'):
        assert m in control_norm, 'missing maintainer script: ' + m + ' (control members: %s)' % sorted(control_norm)

    daemon = data_norm.get('usr/local/bin/swapfixd')
    assert daemon is not None, 'missing binary payload: swapfixd'
    slices = macho_slices(daemon)
    assert (0x100000C, 2) in slices, 'swapfixd must contain arm64e slice: %r' % slices
    assert (0x100000C, 0) in slices, 'swapfixd must contain arm64 slice: %r' % slices
    bundle = data_norm.get('Library/PreferenceBundles/SwapFix.bundle/SwapFix')
    assert bundle is not None, 'missing binary payload: prefs bundle'
    assert (0x100000C, 2) in macho_slices(bundle), 'bundle must contain arm64e slice'
    assert b"--diagnose" in daemon and b"com.swapfix.rh071.snapshot.v10" in daemon
    for key in (b"externalChanges", b"verifiedRestores", b"cpuMs", b"blockedReviews", b"idleDelays", b"channelReconnects"):
        assert key in daemon and key in bundle, key
    assert b"_getrusage" in daemon
    assert b"--fusion" in daemon and b"SFFusionPanel" in bundle
    for key in (b"swapHistory", b"peakUsedBytes", b"forceAppSwap", b"changeCapacity", b"disableReclaim"):
        assert key in daemon and key in bundle, key
    assert b"--report" in daemon and b"--selftest" in daemon and b"--check" in daemon
    for token in (b"com.gavin.swapfix.plist", b"protect_bids", b"swap_gb", b"swap_all_apps", b"dry_run", b"swap_ripe_age", b"freeze_private_shared_pages_ratio", b"basicChecksPassed"):
        assert token in bundle and token in daemon,token
    assert b"importSelection" in bundle
    assert "com.gavin.swapfix" in fields["Conflicts"] and "python" not in fields["Depends"]
    assert not any(n.endswith(".py") or n.startswith("Library/SwapFix/") for n in names)
    check_code(daemon,2)
    # The pinned roothide/theos instance/bundle.mk links bundles with -dynamiclib.
    check_code(bundle,6)
    assert b"/System/Library/PrivateFrameworks/Preferences.framework/Preferences" in bundle
    base='Library/PreferenceBundles/SwapFix.bundle/'
    info=plistlib.loads(data_norm[base+'Info.plist'])
    entry=plistlib.loads(data_norm['Library/PreferenceLoader/Preferences/SwapFix.plist'])['entry']
    launch=plistlib.loads(data_norm['Library/LaunchDaemons/com.swapfix.rh071d.plist'])
    assert launch['ProgramArguments']==['/usr/local/bin/swapfixd'] and launch['Label']=='com.swapfix.rh071d'
    assert info['CFBundleVersion']=='70110'
    assert entry['detail']==info['NSPrincipalClass']=='SwapFixController'
    assert entry['bundle']==info['CFBundleExecutable']=='SwapFix' and base+entry['icon'] in names
    assert b'SwapFixController' in bundle and b'SwapFixAppPicker' in bundle
    assert 'var/lib/swapfix071/version' in names and not any(k.startswith('var/jb/') for k in names)
    print('payload OK:', len(names), 'files; slices:', slices)
    print('VERIFY PASS:', path)


if __name__ == '__main__':
    main()
