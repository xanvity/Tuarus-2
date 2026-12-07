#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT"

if [[ -z "${THEOS:-}" || ! -x "$THEOS/bin/logos.pl" ]]; then
  echo "THEOS must point to an installed Theos checkout."
  exit 1
fi

DEVICE="$(xcrun simctl list devices available -j | python3 -c '
import json, sys
data=json.load(sys.stdin)
choices=[]
for runtime, devices in data["devices"].items():
    if "iOS" not in runtime:
        continue
    for device in devices:
        if device.get("isAvailable") and device.get("name","").startswith("iPhone"):
            choices.append((runtime, device.get("name",""), device["udid"]))
if not choices:
    raise SystemExit("No available iPhone simulator runtime.")
choices.sort()
print(choices[-1][2])
')"

if ! xcrun simctl list devices | grep "$DEVICE" | grep -q "(Booted)"; then
  xcrun simctl boot "$DEVICE"
fi
xcrun simctl bootstatus "$DEVICE" -b

# Invoke through bash so CI does not depend on the repository executable bit.
THEOS="$THEOS" bash ./harness/speed/build.sh
xcrun simctl install "$DEVICE" harness/speed/build/SpeedHarness.app
xcrun simctl launch "$DEVICE" com.vojta.speedharness

# The harness exits after 39 seconds; collect its unified log after it completes.
sleep 42
LOG="harness/speed/build/simulator.log"
xcrun simctl spawn "$DEVICE" log show --last 2m --style compact --predicate 'process == "SpeedHarness"' > "$LOG"

cat "$LOG"
grep -q "PASS 2.0x regression" "$LOG"
test "$(grep -c "PASS 2.0x regression" "$LOG")" -ge 2
if grep -q "FAIL 2.0x regression" "$LOG"; then
  exit 1
fi

echo "Playback speed simulator regression: PASS"
