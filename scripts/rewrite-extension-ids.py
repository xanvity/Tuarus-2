#!/usr/bin/env python3
"""Rebase embedded app-extension bundle IDs when the host app is re-signed."""
import plistlib
import sys
import zipfile


def main():
    if len(sys.argv) != 4:
        raise SystemExit("Usage: rewrite-extension-ids.py INPUT.ipa OUTPUT.ipa NEW_HOST_BUNDLE_ID")

    source_path, output_path, new_host_id = sys.argv[1:]
    if not new_host_id or "." not in new_host_id:
        raise SystemExit("The new host bundle ID must be a valid reverse-DNS identifier.")

    with zipfile.ZipFile(source_path, "r") as source:
        names = source.namelist()
        host_info_path = next(
            (name for name in names
             if name.startswith("Payload/") and name.endswith(".app/Info.plist")
             and "/PlugIns/" not in name),
            None,
        )
        if not host_info_path:
            raise SystemExit("IPA does not contain a host app Info.plist.")

        host = plistlib.loads(source.read(host_info_path))
        old_host_id = host.get("CFBundleIdentifier")
        if not old_host_id:
            raise SystemExit("Host app has no CFBundleIdentifier.")

        changed = 0
        with zipfile.ZipFile(output_path, "w") as target:
            for item in source.infolist():
                data = source.read(item.filename)
                if ("/PlugIns/" in item.filename
                        and item.filename.endswith(".appex/Info.plist")):
                    extension = plistlib.loads(data)
                    old_extension_id = extension.get("CFBundleIdentifier", "")
                    prefix = old_host_id + "."
                    if old_extension_id.startswith(prefix):
                        suffix = old_extension_id[len(old_host_id):]
                        extension["CFBundleIdentifier"] = new_host_id + suffix
                        data = plistlib.dumps(extension, sort_keys=False)
                        changed += 1
                target.writestr(item, data)

    if changed == 0:
        raise SystemExit("No embedded app-extension bundle IDs matched the original host bundle ID.")
    print(f"Rebased {changed} embedded extension bundle ID(s) to {new_host_id}.")


if __name__ == "__main__":
    main()
