"""Joint protocol check. All application identities are synthetic fixtures."""
import base64
import itertools
import json
from pathlib import Path
import plistlib
import subprocess
import sys
from py3.py3_check import report
CAPS = ['0.625','1','2','3','4']
IDS = ['example.fixture.notes','example.fixture.reader','example.fixture.maps','example.fixture.music']
EXPECTED = set(itertools.product(range(5),range(2),range(16),range(2)))

def expected(c,s,m):
    return {'swap_gb':CAPS[c], 'swap_all_apps':bool(s), 'protect_bids':[x for i,x in enumerate(IDS) if m & (1<<i)]}

def check(data,c,s,m,b):
    assert data.startswith(b'bplist00') if b else data.lstrip().startswith(b'<?xml')
    raw=plistlib.loads(data)
    assert raw==expected(c,s,m)
    assert type(raw['swap_gb']) is str and type(raw['swap_all_apps']) is bool
    r,code=report(data)
    assert code==0 and r['configValid'] is True
    p=r['requested']
    assert p['capacityGiB']==CAPS[c] and p['capacityPresent'] is True and p['capacityStoredType']=='string'
    assert p['swapAllAppsRequested'] is bool(s) and p['protectedAppCount']==m.bit_count() and p['duplicateAppCount']==0
    assert p['legacyEnableRequested'] is False and p['patchRequested'] is False
    assert r['policyApplied'] is False and r['policySupported'] is False and r['automaticService'] is False
    assert all(x not in json.dumps(r) for x in IDS)

def main():
    mode,binary=sys.argv[1:]
    rows=subprocess.run([binary],check=True,capture_output=True,text=True,timeout=10).stdout.splitlines()
    seen=set()
    for line in rows:
        if mode=='foundation':
            c,s,m,b,x=line.split('\t'); c,s,m,b=map(int,(c,s,m,b)); cases=[(b,base64.b64decode(x,validate=True))]
        elif mode=='portable':
            c,s,m,cap,sw,*ids=line.split('\t'); c,s,m=map(int,(c,s,m)); raw={'swap_gb':cap,'swap_all_apps':bool(int(sw)),'protect_bids':ids}
            cases=[(b,plistlib.dumps(raw,fmt=fmt)) for b,fmt in enumerate((plistlib.FMT_XML,plistlib.FMT_BINARY))]
        else: raise ValueError(mode)
        for b,data in cases:
            key=c,s,m,b
            assert key in EXPECTED and key not in seen
            check(data,*key); seen.add(key)
    assert seen==EXPECTED
    print(f'PASS {len(seen)} {mode} panel-to-py3 cases; no policy applied')

if __name__=='__main__': main()
