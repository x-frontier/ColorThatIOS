#!/usr/bin/env python3
"""Finale script parity guard: link-finale.sh vs link-finale.bat.

The finale link has two hand-maintained twins (POSIX shell for
Linux/macOS, batch for the Windows no-Mac finale). They must enforce
the same pre-link guards and link with the same flags/symbols, or the
Windows finale silently accepts inputs the shell script rejects (or
vice versa) and fails late -- after ESign, on the phone. This test
fails if the twins drift on the invariants below. It cannot run the
batch file; it checks the text both scripts commit to.

Known accepted difference: the .sh enforces ld64.lld >= 19, the .bat
only prints the version (batch version parsing is fragile; the .bat
tells the user to verify 19+ manually).

Run: python3 tools/finale-link/tests/test_finale_script_parity.py
"""
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parents[3]
SH = (ROOT / "tools/finale-link/link-finale.sh").read_text()
BAT = (ROOT / "tools/finale-link/link-finale.bat").read_text()

SYMBOL = re.compile(r"\b(?:ps_ios|g_recomp)_[a-z_]+\b")


def sh_default(name: str) -> str:
    m = re.search(rf'^{name}="\$\{{{name}:-(.+)\}}"', SH, re.M)
    return m.group(1) if m else ""


def bat_default(name: str) -> str:
    m = re.search(rf'^if "%{name}%"=="" set {name}=(.+)$', BAT, re.M)
    return m.group(1).strip() if m else ""


def bat_for_lists() -> list:
    """Symbol lists of each `for %%S in (...) do` block in the .bat."""
    lists = []
    for m in re.finditer(r"for %%S in \((.*?)\) do \(", BAT, re.S):
        lists.append(set(SYMBOL.findall(m.group(1))))
    return lists


def main() -> int:
    failures = []

    def check(label, cond):
        print(("OK: " if cond else "FAIL: ") + label)
        if not cond:
            failures.append(label)

    # Same defaults, so both twins build the same bundle by default.
    for name in ("APP_NAME", "DEPLOYMENT_TARGET"):
        check(f"{name} default matches ({sh_default(name)!r})",
              sh_default(name) and sh_default(name) == bat_default(name))
    check("OUT_IPA default matches",
          sh_default("OUT_IPA").replace("/", "\\") == bat_default("OUT_IPA"))

    # Same pre-link guards in both twins.
    for needle, label in [
        ("check_info_plist.py", "Info.plist executable/min-OS check"),
        ("unknown-symbols.txt", "unclassified-symbols refusal"),
        ("no .o files in", "empty GAME_OBJ_DIR refusal"),
        ("GAME_OBJ_DIR not found", "missing GAME_OBJ_DIR refusal"),
        ("REGISTRATION_O not found", "missing REGISTRATION_O refusal"),
    ]:
        check(f"both scripts enforce: {label}",
              needle in SH and needle in BAT)

    # Same link flags.
    for flag in ("-arch arm64", "-platform_version ios", "-e _main",
                 "-dead_strip", "-export_dynamic", "-ObjC"):
        check(f"both scripts link with {flag}", flag in SH and flag in BAT)

    # Force-keep symbol set identical across twins, and the .bat
    # link-map check covers the full force-keep list (the .sh checks
    # its full PS_IOS_SYMBOLS list by construction).
    sh_symbols = set(SYMBOL.findall(SH))
    lists = bat_for_lists()
    check("bat has force-keep and link-map symbol lists", len(lists) == 2)
    if len(lists) == 2:
        check(f"force-keep symbols match sh ({len(sh_symbols)} symbols)",
              lists[0] == sh_symbols)
        check("bat link-map check covers full force-keep list",
              lists[1] == lists[0])

    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
