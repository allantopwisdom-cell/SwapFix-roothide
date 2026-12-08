#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
APP="$RUNNER_TEMP/PanelLab.app"
mkdir -p "$APP"
cp "$ROOT/Info.plist" "$APP/Info.plist"
SDK="$(xcrun --sdk iphonesimulator --show-sdk-path)"
ARCH="$(uname -m)"
xcrun --sdk iphonesimulator clang -target "$ARCH-apple-ios16.0-simulator" -isysroot "$SDK" -Wall -Wextra -Werror -std=c11 -c "$ROOT/PanelModel.c" -o "$RUNNER_TEMP/panelmodel.o"
xcrun --sdk iphonesimulator clang -target "$ARCH-apple-ios16.0-simulator" -isysroot "$SDK" -Wall -Wextra -Werror -Wno-deprecated-declarations -fobjc-arc -framework UIKit -framework Foundation "$ROOT/PanelPreview.m" "$ROOT/PanelPayload.m" "$ROOT/AppMain.m" "$ROOT/../memorybackend-readonly/MemoryBackend.c" "$RUNNER_TEMP/panelmodel.o" -o "$APP/PanelLab"
codesign --force --sign - "$APP"
DEVICE="$(xcrun simctl list devices available --json | python3 -c 'import json,sys; d=json.load(sys.stdin)["devices"]; rows=[x for k,v in d.items() if ".iOS-" in k for x in v if x["name"].startswith("iPhone") and x.get("isAvailable",False)]; assert rows,"No available iPhone simulator"; print(next((x for x in rows if x["state"]=="Booted"),rows[-1])["udid"])')"
if ! xcrun simctl boot "$DEVICE"; then echo "Boot command returned nonzero; bootstatus will verify."; fi
xcrun simctl bootstatus "$DEVICE" -b
BUNDLE=example.swapfix.panelpreviewlab
xcrun simctl install "$DEVICE" "$APP"
trap 'xcrun simctl terminate "$DEVICE" "$BUNDLE" >/dev/null 2>&1 || true; xcrun simctl uninstall "$DEVICE" "$BUNDLE" >/dev/null 2>&1 || true' EXIT
xcrun simctl launch "$DEVICE" "$BUNDLE" --self-test
DATA="$(xcrun simctl get_app_container "$DEVICE" "$BUNDLE" data)"
REPORT="$DATA/Documents/panel-lab-result.json"
for _ in $(seq 1 45); do
  if test -s "$REPORT"; then break; fi
  sleep 1
done
test -s "$REPORT"
cat "$REPORT"
python3 - "$REPORT" <<'PY'
import json,sys
r=json.load(open(sys.argv[1]))
expected=set("initialLoad defaultCapacity fiveCapacityChoices caseInsensitiveSearch emptySearch selectionSurvivesSearch deselection switchAction previewNavigation plistRoundTrip returnNavigation returnModelState repeatedNavigation duplicatePushGuard searchQueryAfterReturn filteredSelectionAfterReturn freshController observationSection observationUnavailableNoFakeBytes observationHeadroomLabel observationRefreshRetainsModel noPolicyClaim".split())
assert r["passed"] is True and set(r["checks"])==expected and all(v is True for v in r["checks"].values()), r
assert r["synthetic"] is True and r["policyApplied"] is False and r["settingsIntegration"] is False and r["physicalTapTest"] is False
print("PASS 22 simulator controller integration checks")
PY
