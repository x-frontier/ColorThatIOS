#!/usr/bin/env python3
"""Framework consistency guard: no Mac, no SDK, no game code.

Three lists must agree or the finale link breaks silently:
  1. `import X` lines in ios-shell/App/*.swift
  2. `-framework X` flags in tools/package-shell-ipa.sh (shell build)
  3. FRAMEWORKS in tools/finale-link/generate_stubs.py (stub sysroot
     the no-Mac finale link resolves against)

If the shell gains an import that (2) lacks, the shell build fails;
if (3) lacks it, generate_stubs.py leaves its symbols unclassified
(unknown-symbols.txt) and the finale link refuses to run. Catch the
drift here instead. `import Darwin` is exempt: it is libSystem, not
a framework, and generate_stubs.py maps it via LIBSYSTEM.

Run: python3 tools/finale-link/tests/test_framework_consistency.py
"""
import ast
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parents[3]
EXEMPT_IMPORTS = {"Darwin"}


def swift_imports() -> set:
    imports = set()
    for src in sorted((ROOT / "ios-shell/App").glob("*.swift")):
        imports.update(re.findall(r"^import\s+(\w+)", src.read_text(), re.M))
    return imports - EXEMPT_IMPORTS


def shell_frameworks() -> set:
    script = (ROOT / "tools/package-shell-ipa.sh").read_text()
    return set(re.findall(r"-framework\s+(\w+)", script))


def stub_frameworks() -> set:
    tree = ast.parse((ROOT / "tools/finale-link/generate_stubs.py").read_text())
    for node in tree.body:
        if isinstance(node, ast.Assign) and any(
            isinstance(t, ast.Name) and t.id == "FRAMEWORKS" for t in node.targets
        ):
            return {elt.value for elt in node.value.elts}
    raise AssertionError("FRAMEWORKS not found in generate_stubs.py")


def main() -> int:
    imports, shell, stubs = swift_imports(), shell_frameworks(), stub_frameworks()
    failures = []
    if imports - shell:
        failures.append(
            f"Swift imports missing from package-shell-ipa.sh -framework: "
            f"{sorted(imports - shell)}")
    if imports - stubs:
        failures.append(
            f"Swift imports missing from generate_stubs.py FRAMEWORKS: "
            f"{sorted(imports - stubs)}")
    if shell - stubs:
        failures.append(
            f"package-shell-ipa.sh frameworks missing from generate_stubs.py "
            f"FRAMEWORKS: {sorted(shell - stubs)}")
    for f in failures:
        print(f"FAIL: {f}", file=sys.stderr)
    if failures:
        return 1
    print(f"OK: {len(imports)} Swift imports covered by shell build "
          f"({len(shell)} frameworks) and stub sysroot ({len(stubs)} frameworks)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
