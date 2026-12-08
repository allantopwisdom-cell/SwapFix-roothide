import json, subprocess, sys
binary=sys.argv[1]
r=subprocess.run([binary],capture_output=True,text=True,check=True,timeout=5)
v=json.loads(r.stdout)
assert v["scope"]=="read_only"
assert v["policyApplied"] is False
assert len(v["capabilities"])==5 and all(x is False for x in v["capabilities"].values())
s=v["swap"]
assert s["state"] in ("available","access_denied","read_failed","unexpected_structure_size","unsupported")
if s["state"]=="available":
    assert all(type(s[k]) is int and s[k]>=0 for k in ("allocatedBytes","usedBytes","freeBytes","pageSize"))
else:
    assert set(s)=={"state","errno"}
if not v["processHeadroom"]["available"]:
    assert "bytes" not in v["processHeadroom"]
assert subprocess.run([binary,"unused"],capture_output=True,timeout=5).returncode==2
print(r.stdout.strip())
print("PASS live read-only report schema and refusal of unexpected arguments")
