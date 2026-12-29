#!/usr/bin/env python3
"""Bridge consistency guard: no Mac, no SDK, no game code.

The ps_ios_* C bridge is declared in the Paint Splash patch
(runtime/src/ios/ios_bridge.h), resolved by name from Swift
(ios-shell/App/RuntimeBridge.swift, dlsym), and force-kept by name in
the finale link scripts (tools/finale-link/link-finale.{sh,bat}).
Nothing type-checks those four lists against each other: a rename or
addition in one place silently breaks the finale build (dlsym returns
nil, or dead-stripping drops the bridge). This test fails if the
symbol sets drift apart.

Run: python3 tools/finale-link/tests/test_bridge_consistency.py
"""
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parents[3]


def header_symbols() -> set:
    patch = (ROOT / "patches/paintsplash/0001-ios-runtime-target.patch").read_text()
    # Only added lines of the ios_bridge.h hunk declare the bridge.
    syms = set()
    in_bridge_h = False
    for line in patch.splitlines():
        if line.startswith("diff --git"):
            in_bridge_h = line.endswith("runtime/src/ios/ios_bridge.h")
        elif in_bridge_h and line.startswith("+"):
            m = re.match(r"\+\s*(?:int|void)\s+(ps_ios_[a-z_]+)\s*\(", line)
            if m:
                syms.add(m.group(1))
    return syms


def swift_symbols() -> set:
    src = (ROOT / "ios-shell/App/RuntimeBridge.swift").read_text()
    return set(re.findall(r'resolve\(\s*"(ps_ios_[a-z_]+)"', src))


def link_script_symbols(name: str) -> set:
    src = (ROOT / "tools/finale-link" / name).read_text()
    # Force-keep list entries are bare symbol names; drop the ps_ios_
    # prefix pattern used by the link-map verification grep.
    return {s for s in re.findall(r"\bps_ios_[a-z_]+\b", src)} - {"ps_ios_"}


def main() -> int:
    header = header_symbols()
    if not header:
        print("FAIL: no ps_ios_* declarations found in patch ios_bridge.h")
        return 1
    ok = True
    for label, syms in [
        ("RuntimeBridge.swift resolve list", swift_symbols()),
        ("link-finale.sh force-keep list", link_script_symbols("link-finale.sh")),
        ("link-finale.bat force-keep list", link_script_symbols("link-finale.bat")),
    ]:
        if syms != header:
            ok = False
            print(f"FAIL: {label} drifted from ios_bridge.h")
            print(f"  missing: {sorted(header - syms)}")
            print(f"  extra:   {sorted(syms - header)}")
        else:
            print(f"OK: {label} matches ios_bridge.h ({len(header)} symbols)")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
