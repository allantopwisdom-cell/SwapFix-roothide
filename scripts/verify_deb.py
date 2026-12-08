#!/usr/bin/env python3
"""校验最终 deb：ar 成员、control 关键字段、载荷清单、Mach-O 切片。

用 dpkg-deb --ctrl-tarfile / --fsys-tarfile 提取（与 data 压缩格式无关，
本构建使用 xz），避免手工解 ar/xz。要求 macOS runner 已 brew install dpkg。
"""
import io
import sys
import struct
import tarfile
import subprocess
import plistlib


def run(*args):
    p = subprocess.run(args, stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=240)
    assert p.returncode == 0, '%s failed: %s' % (args[0], p.stderr.decode(errors='replace'))
    return p.stdout


def untar(blob):
    entries = {}
    with tarfile.open(fileobj=io.BytesIO(blob), mode='r:') as t:
        for m in t.getmembers():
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
    assert fields.get('Package') == 'com.gavin.swapfix', fields.get('Package')
    assert fields.get('Architecture') == 'iphoneos-arm64e', fields.get('Architecture')
    assert 'preferenceloader' in fields.get('Depends', ''), fields.get('Depends')
    print('control OK:', fields.get('Package'), fields.get('Version'))

    data = untar(run('dpkg-deb', '--fsys-tarfile', path))
    names = set(n.lstrip('./') for n in data)
    data_norm = {k.lstrip('./'): v for k, v in data.items()}
    expect = {
        'usr/local/bin/swapfixd',
        'Library/PreferenceBundles/SwapFixRC3.bundle/SwapFixRC3',
        'Library/PreferenceBundles/SwapFixRC3.bundle/Info.plist',
        'Library/PreferenceLoader/Preferences/SwapFix.plist',
        'Library/LaunchDaemons/com.gavin.swapfixd.plist',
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
    bundle = data_norm.get('Library/PreferenceBundles/SwapFixRC3.bundle/SwapFixRC3')
    assert bundle is not None, 'missing binary payload: prefs bundle'
    assert (0x100000C, 2) in macho_slices(bundle), 'bundle must contain arm64e slice'
    info = plistlib.loads(data_norm['Library/PreferenceBundles/SwapFixRC3.bundle/Info.plist'])
    entry = plistlib.loads(data_norm['Library/PreferenceLoader/Preferences/SwapFix.plist'])['entry']
    root = plistlib.loads(data_norm['Library/PreferenceBundles/SwapFixRC3.bundle/Root.plist'])
    assert info['CFBundleExecutable'] == entry['bundle'] == 'SwapFixRC3'
    assert info['NSPrincipalClass'] == entry['detail'] == 'SFRC3Controller'
    assert entry['label'] == 'SwapFix RC3'
    assert fields['Version'] == '1.1.4~rc3'
    assert root['title'] == 'SwapFix RC3'
    details = [item.get('detail') for item in root['items']]
    assert 'SFRC3CapacityPicker' in details and 'SFRC3AppPicker' in details
    for marker in (b'SFRC3Controller', b'SFRC3CapacityPicker', b'SFRC3AppPicker',
                   b'setCapacity:specifier:', b'setAppValue:specifier:',
                   b'swapfix.rc3.summary.json', b'enable_apply_20f66_rc3'):
        assert marker in bundle, 'missing binary marker: %r' % marker
    assert b'enable_apply_20f66_rc3' in daemon
    assert b'swapfix.rc3.summary.json' in daemon
    assert b'Preferences' in control_norm['postinst']
    print('RC3 bundle / plist / selector / service identity verified')
    print('payload OK:', len(names), 'files; slices:', slices)
    print('VERIFY PASS:', path)


if __name__ == '__main__':
    main()
