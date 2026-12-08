"""Extract only the pure parser from the exact frozen RC1 source blob."""
import hashlib
import pathlib
import sys

src = pathlib.Path(sys.argv[1]).read_bytes()
blob = hashlib.sha1(b"blob " + str(len(src)).encode() + b"\0" + src).hexdigest()
if blob != "afe64a7dfa21b109ae37179a98f010200abd4158":
    raise SystemExit("Frozen RC1 parser source blob mismatch: " + blob)
s = src.decode("utf-8")
start = s.index("static const NSUInteger Limit =")
end = s.index("static NSDictionary *ReadFile(", start)
body = s[start:end]
assert "static NSDictionary *Normalize(" in body and "static NSDictionary *Parse(" in body
pathlib.Path(sys.argv[2]).write_text("/* Pure parser extracted from frozen RC1 blob. */\n" + body)
print("PASS exact RC1 parser source blob")
