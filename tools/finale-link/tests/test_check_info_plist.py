#!/usr/bin/env python3
"""Tests for check_info_plist.py against the real shell Info.plist."""
import pathlib
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parents[3]
CHECK = ROOT / "tools/finale-link/check_info_plist.py"
PLIST = ROOT / "ios-shell/Resources/Info.plist"


def run(*args):
    return subprocess.run(
        [sys.executable, str(CHECK), *args],
        capture_output=True, text=True)


def main():
    ok = run(str(PLIST), "ColorSplashShell", "17.0")
    assert ok.returncode == 0, ok.stderr
    assert "bundle-id=dev.colorsplash.shell" in ok.stdout, ok.stdout
    print("OK: real Info.plist passes for ColorSplashShell / 17.0")

    bad_name = run(str(PLIST), "WrongName", "17.0")
    assert bad_name.returncode == 1, bad_name.stdout
    assert "CFBundleExecutable" in bad_name.stderr, bad_name.stderr
    print("OK: APP_NAME mismatch rejected")

    bad_os = run(str(PLIST), "ColorSplashShell", "16.0")
    assert bad_os.returncode == 1, bad_os.stdout
    assert "MinimumOSVersion" in bad_os.stderr, bad_os.stderr
    print("OK: DEPLOYMENT_TARGET mismatch rejected")


if __name__ == "__main__":
    main()
