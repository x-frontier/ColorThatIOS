#!/usr/bin/env python3
"""Validate the finale Info.plist against the link parameters.

link-finale.sh/.bat assemble Payload/<APP_NAME>.app with the linked
binary named <APP_NAME> and copy INFO_PLIST in verbatim. If the
plist's CFBundleExecutable does not match APP_NAME, iOS/ESign get an
app whose executable does not exist; if MinimumOSVersion disagrees
with the link's deployment target, the bundle lies about the binary.
package-shell-ipa.sh already checks the executable name on macOS;
this is the same check for the no-Mac finale, runnable anywhere.

Usage: check_info_plist.py INFO_PLIST APP_NAME DEPLOYMENT_TARGET
Prints the bundle identifier (must match the ESign provisioning
profile if it is explicit-App-ID) and exits nonzero on mismatch.
"""
import plistlib
import sys


def main(argv):
    if len(argv) != 4:
        print(__doc__, file=sys.stderr)
        return 2
    path, app_name, deployment_target = argv[1], argv[2], argv[3]
    with open(path, "rb") as f:
        plist = plistlib.load(f)

    executable = plist.get("CFBundleExecutable")
    if executable != app_name:
        print(
            f"ERROR: CFBundleExecutable is {executable!r}, expected "
            f"{app_name!r} (the linked binary name). Fix INFO_PLIST or "
            f"APP_NAME; an app whose plist names a missing executable "
            f"will not launch after ESign signing.",
            file=sys.stderr,
        )
        return 1

    minimum_os = plist.get("MinimumOSVersion")
    if minimum_os != deployment_target:
        print(
            f"ERROR: MinimumOSVersion is {minimum_os!r}, expected "
            f"{deployment_target!r} (DEPLOYMENT_TARGET). Fix INFO_PLIST "
            f"or DEPLOYMENT_TARGET so the bundle matches the binary.",
            file=sys.stderr,
        )
        return 1

    bundle_id = plist.get("CFBundleIdentifier", "<missing>")
    print(f"Info.plist OK: executable={executable} "
          f"MinimumOSVersion={minimum_os} bundle-id={bundle_id}")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
