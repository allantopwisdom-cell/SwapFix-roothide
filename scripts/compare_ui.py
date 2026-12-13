#!/usr/bin/env python3
"""Compare supplied 2.1.6 and 0.7.1 files without installing or running package code."""
import hashlib
import io
import json
from pathlib import Path
import plistlib
import re
import struct
import subprocess
import sys
import tarfile
import zipfile


def digest(b):
    return hashlib.sha256(b).hexdigest()


def macho(data):
    magic, cpu, subtype, kind, ncmds, size = struct.unpack_from('<6I', data)
    assert magic == 0xfeedfacf and cpu == 0x0100000c and 32 + size <= len(data)
    pos, minos, signature = 32, None, False
    for _ in range(ncmds):
        tag, length = struct.unpack_from('<II', data, pos)
        assert length >= 8 and pos + length <= 32 + size
        if tag in (0x32, 0x25):
            v, = struct.unpack_from('<I', data, pos + (12 if tag == 0x32 else 8))
            minos = '%d.%d.%d' % (v >> 16, (v >> 8) & 255, v & 255)
        if tag == 0x1d:
            signature = True
        pos += length
    assert pos == 32 + size
    return dict(cpu={0:'arm64', 2:'arm64e'}[subtype & 0xffffff], minimumOS=minos,
                type={2:'executable',8:'bundle'}[kind], hasSignatureCommand=signature,
                bytes=len(data), sha256=digest(data))


def source_methods(src):
    methods = {}
    for name, data in src.items():
        if not name.endswith('.m') or '/plugin/' not in '/'+name:
            continue
        for cls, body in re.findall(r'@implementation\s+(\w+)(.*?)@end', data.decode(), re.S):
            matches = set()
            for decl in re.findall(r'^-\s*\([^)]+\)\s*([^{};]+)\{', body, re.M):
                parts = re.findall(r'(\w+)\s*:', decl)
                matches.add(''.join(k+':' for k in parts) if parts else decl.strip())
            methods[cls] = matches
    return methods


def main(deb, archive):
    assert digest(Path(deb).read_bytes()) == '1b178be78df1a24e8ae8ee43c5bb987c06e98a7b0f4efe338ab2d153a124da26'
    assert digest(Path(archive).read_bytes()) == '69d2446e30f9b0ed04dc21979bd824a4cb979a5fc4a9d98c48b711a6ccf5fed7'
    with zipfile.ZipFile(archive, metadata_encoding='utf-8') as z:
        src = {n:z.read(n) for n in z.namelist() if not n.endswith('/')}
    raw = subprocess.check_output(['dpkg-deb','--fsys-tarfile',deb])
    with tarfile.open(fileobj=io.BytesIO(raw)) as t:
        pkg = {m.name.removeprefix('./'):t.extractfile(m).read() for m in t if m.isfile()}
    path = 'Library/PreferenceBundles/SwapFix.bundle/'
    plugin = pkg[path+'SwapFix']
    profile_keys = json.loads(pkg['Library/SwapFix/profiles.json'])['profiles'].keys()
    symbols = {}
    for cls, selector in re.findall(rb'-\[(SwapFix\w*) ([.\w:]+)\]',plugin):
        symbols.setdefault(cls.decode(),set()).add(selector.decode())
    sources = source_methods(src)
    mapped = {k:dict(matched=sorted(v & sources.get(k,set())),
                     binaryOnly=sorted(v - sources.get(k,set())),
                     sourceOnly=sorted(sources.get(k,set()) - v)) for k,v in symbols.items()}
    files = {}
    for k in ['Info.plist','Root.plist','icon@2x.png','SwapFix.plist']:
        a = next(src[n] for n in src if ('/plugin/'+k) in '/'+n)
        b = pkg['Library/PreferenceLoader/Preferences/'+k if k=='SwapFix.plist' else path+k]
        files[k] = {'sameBytes':a==b,'sha071':digest(a),'sha216':digest(b)}
    out = dict(packageFiles=len(pkg),pythonFiles=sum(n.endswith('.py') for n in pkg),
               binaries={'preferences':macho(plugin),'launcher':macho(pkg['Library/SwapFix/swapfix-launch'])},
               bundleClass=plistlib.loads(pkg[path+'Info.plist'])['NSPrincipalClass'],
               rootMenu=[x.get('label') for x in plistlib.loads(pkg[path+'Root.plist'])['items']],
               profilesForModel=sorted(k for k in profile_keys if k.startswith('iPhone15,3/')),
               exactProfile='iPhone15,3/20F66' in profile_keys, resources=files,
               sourceClassesWithoutSymbols=sorted(set(sources)-set(symbols)),methods=mapped)
    assert len(symbols)==4 and sum(len(v['matched']) for v in mapped.values())>15
    print(json.dumps(out,ensure_ascii=False,indent=2,sort_keys=True))


if __name__ == '__main__':
    main(*sys.argv[1:])
