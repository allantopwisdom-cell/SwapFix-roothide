"""Check SDK identity before compile. No device access."""
import json
import pathlib
import plistlib
import sys
root = pathlib.Path(sys.argv[1])
assert root.is_dir() and root.name == "iPhoneOS16.5.sdk"
if (root / "SDKSettings.plist").is_file():
    data = plistlib.loads((root / "SDKSettings.plist").read_bytes())
elif (root / "SDKSettings.json").is_file():
    data = json.loads((root / "SDKSettings.json").read_text())
else:
    raise SystemExit("SDK settings not found")
# Apple iOS 16.5 release notes specify the iOS 16.4 SDK.
# Pinned Theos directory label is not the SDK metadata version.
assert str(data.get("Version")) in {"16.4", "16.4.0"}, data.get("Version")
assert (root / "System/Library/Frameworks/Foundation.framework/Headers/Foundation.h").is_file()
print("PASS pinned SDK metadata", data["Version"], "for iOS 16.5 compatibility target")
