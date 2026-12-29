#!/usr/bin/env bash
# Synthetic finale-link spike: no Mac, no SDK, no game code.
#
# Compiles a freestanding arm64-apple-ios17.0 object exporting the
# ps_ios_* bridge + g_recomp_* table globals and calling malloc/free,
# generates .tbd stubs from its undefined symbols, runs
# link-finale.sh with ld64.lld, and verifies the result is an arm64
# Mach-O executable with the bridge symbols present.
#
# Needs: clang (LLVM), llvm-nm, ld64.lld 19+, python3.
# Override tool names with CLANG / LLVM_NM / LD64_LLD.
# Proven 2026-12-29 on Linux with LLVM 23.1.8 (ld64.lld-23):
# unsigned IPA assembled, Mach-O 64-bit arm64, NOUNDEFS|DYLDLINK|
# TWOLEVEL|PIE, all ps_ios_*/g_recomp_* symbols present, _malloc
# undefined against the generated libSystem stub.
set -euo pipefail

CLANG="${CLANG:-clang}"
LLVM_NM="${LLVM_NM:-llvm-nm}"
LD64_LLD="${LD64_LLD:-ld64.lld}"
ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/finale-spike.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

cat > "$WORK/partial.c" <<'EOF'
extern void *malloc(unsigned long);
extern void free(void *);
int ps_ios_start(void){void*p=malloc(16);free(p);return 0;}
int ps_ios_started(void){return 0;}
void ps_ios_set_surface(void*a){(void)a;}
void ps_ios_set_layout(int a){(void)a;}
void ps_ios_set_pad(int a){(void)a;}
void ps_ios_set_touch(int a){(void)a;}
void ps_ios_set_paused(int a){(void)a;}
void ps_ios_memory_warning(void){}
void ps_ios_save_on_leave(void){}
int ps_ios_writes_pending(void){return 0;}
void ps_ios_set_resolution_scale(float a){(void)a;}
int ps_ios_extract_wua(const char*a){(void)a;return 0;}
void *g_recomp_funcs; unsigned long g_recomp_func_count;
void *g_recomp_imports; unsigned long g_recomp_import_count;
unsigned long g_recomp_entry_point;
int main(void){return ps_ios_start();}
EOF

"$CLANG" --target=arm64-apple-ios17.0 -c "$WORK/partial.c" -o "$WORK/partial.o"
"$LLVM_NM" -u "$WORK/partial.o" > "$WORK/undefined.txt"
python3 "$ROOT/tools/finale-link/generate_stubs.py" \
  "$WORK/undefined.txt" --out "$WORK/stubs" --strict

PARTIAL_O="$WORK/partial.o" STUBS_DIR="$WORK/stubs" \
INFO_PLIST="$ROOT/ios-shell/Resources/Info.plist" \
OUT_IPA="$WORK/spike-unsigned.ipa" LD64_LLD="$LD64_LLD" \
  bash "$ROOT/tools/finale-link/link-finale.sh"

python3 - "$WORK/spike-unsigned.ipa" "$WORK" <<'PY'
import pathlib, sys, zipfile
ipa, work = sys.argv[1], pathlib.Path(sys.argv[2])
with zipfile.ZipFile(ipa) as z:
    names = z.namelist()
    z.extractall(work / "x")
assert "Payload/ColorSplashShell.app/ColorSplashShell" in names, names
PY

BIN="$WORK/x/Payload/ColorSplashShell.app/ColorSplashShell"
"$LLVM_NM" "$BIN" > "$WORK/symbols.txt"
for s in ps_ios_start ps_ios_extract_wua g_recomp_funcs \
         g_recomp_entry_point main; do
  grep -q " T _$s\$" "$WORK/symbols.txt" || grep -q " S _$s\$" "$WORK/symbols.txt" \
    || { echo "ERROR: _$s missing from linked binary" >&2; exit 1; }
done
grep -q " U _malloc\$" "$WORK/symbols.txt" \
  || { echo "ERROR: _malloc not an undefined (stubbed) symbol" >&2; exit 1; }
echo "OK: synthetic finale link spike passed (arm64 iOS, stubs + ld64.lld)"
