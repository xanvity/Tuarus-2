
#!/usr/bin/env python3
"""Merge Taurus permissions while preserving Spotify's existing Info.plist settings."""

import plistlib
import sys


def main():
    if len(sys.argv) != 4:
        raise SystemExit(
            "Usage: merge-local-network-plist.py ORIGINAL.plist ADDITIONS.plist OUTPUT.plist"
        )

    original_path = sys.argv[1]
    additions_path = sys.argv[2]
    output_path = sys.argv[3]

    with open(original_path, "rb") as source:
        original = plistlib.load(source)

    with open(additions_path, "rb") as additions:
        overlay = plistlib.load(additions)

    if not isinstance(original, dict) or not isinstance(overlay, dict):
        raise ValueError("Both property lists must contain dictionaries.")

    # Preserve Spotify's existing Bonjour service declarations.
    services = original.get("NSBonjourServices", [])

    if not isinstance(services, list):
        raise ValueError("Spotify's NSBonjourServices is not an array")

    additional_services = overlay.get("NSBonjourServices", [])

    if not isinstance(additional_services, list):
        raise ValueError("Taurus's NSBonjourServices is not an array")

    overlay["NSBonjourServices"] = list(
        dict.fromkeys(services + additional_services)
    )

    # Preserve Spotify's existing local network permission.
    if not original.get("NSLocalNetworkUsageDescription"):
        overlay["NSLocalNetworkUsageDescription"] = (
            "Find nearby speakers and devices for Spotify Connect and Cast."
        )

    # ActivityKit requires this host-app declaration before Activity.request can succeed.
    # Preserve all other Spotify Info.plist values while enabling Taurus Live Activities.
    overlay["NSSupportsLiveActivities"] = True

    # Flashlight Sync microphone permission.
    if not original.get("NSMicrophoneUsageDescription"):
        overlay["NSMicrophoneUsageDescription"] = (
            "Taurus uses the microphone to synchronize your flashlight with music."
        )

    # Write the merged overlay for the existing packaging pipeline.
    with open(output_path, "wb") as output:
        plistlib.dump(overlay, output, sort_keys=False)

    print("[Taurus] Info.plist permissions merged successfully.")
    print("[Taurus] Microphone permission included.")


if __name__ == "__main__":
    main()
