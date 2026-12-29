#!/usr/bin/env bash
# Finale link without a Mac: ld64.lld final link + bundle assembly.
#
# Inputs (all local; game objects never leave this machine):
#   PARTIAL_O      shell+runtime+SDL3+MoltenVK partial link (ld -r)
#                  built by GitHub Actions on a macOS runner.  For the
#                  link/sign spike this may be the weak-empty-table
#                  build; for the real finale it is the same object.
#   GAME_OBJ_DIR   directory of recompiled m_<hash>.o game objects
#                  (omit/empty for the shell-only spike)
#   REGISTRATION_O generated registration unit object (omit for spike)
#   STUBS_DIR      stub sysroot from generate_stubs.py
#   INFO_PLIST     ios-shell/Resources/Info.plist (bundle id must match
#                  the ESign provisioning profile if it is explicit)
# Output: unsigned IPA.  Signing is a manual ESign step on the phone;
# this script never signs and never uploads anything.
#
# Usage:
#   PARTIAL_O=partial.o STUBS_DIR=stubs INFO_PLIST=Info.plist \
#     [GAME_OBJ_DIR=game-objects] [REGISTRATION_O=registration.o] \
#     [APP_NAME=ColorSplashShell] [OUT_IPA=dist/ColorSplash-unsigned.ipa] \
#     [LD64_LLD=ld64.lld] tools/finale-link/link-finale.sh
set -euo pipefail

APP_NAME="${APP_NAME:-ColorSplashShell}"
OUT_IPA="${OUT_IPA:-dist/ColorSplash-unsigned.ipa}"
LD64_LLD="${LD64_LLD:-ld64.lld}"
DEPLOYMENT_TARGET="${DEPLOYMENT_TARGET:-17.0}"

fail() { echo "ERROR: $*" >&2; exit 1; }
[ -n "${PARTIAL_O:-}" ] && [ -f "$PARTIAL_O" ] || fail "PARTIAL_O not set/found"
[ -n "${STUBS_DIR:-}" ] && [ -d "$STUBS_DIR" ] || fail "STUBS_DIR not set/found"
[ -n "${INFO_PLIST:-}" ] && [ -f "$INFO_PLIST" ] || fail "INFO_PLIST not set/found"
command -v "$LD64_LLD" >/dev/null 2>&1 || fail "$LD64_LLD not found (LLVM 19+ required)"

# ld64.lld <= 18 miswires ObjC selector stubs; refuse it.
VER="$("$LD64_LLD" --version | head -1)"
MAJOR="$(printf '%s' "$VER" | grep -oE '[0-9]+' | head -1 || true)"
[ -n "$MAJOR" ] && [ "$MAJOR" -ge 19 ] || fail "need ld64.lld 19+, got: $VER"
echo "==> $VER"

if [ -f "$STUBS_DIR/unknown-symbols.txt" ]; then
  fail "unclassified symbols in $STUBS_DIR/unknown-symbols.txt -- pin them with generate_stubs.py --map, do not guess"
fi

# The plist is copied verbatim into the .app, so its
# CFBundleExecutable must name the binary we link ($APP_NAME) and its
# MinimumOSVersion must match the deployment target, or the signed
# app will not launch. Fail before linking, not after ESign.
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
python3 "$SCRIPT_DIR/check_info_plist.py" \
  "$INFO_PLIST" "$APP_NAME" "$DEPLOYMENT_TARGET" \
  || fail "INFO_PLIST does not match APP_NAME/DEPLOYMENT_TARGET"

# Force-keep the shell<->runtime bridge: RuntimeBridge.swift resolves
# these via dlsym, so nothing references them at link time and
# -dead_strip would drop them.  -export_dynamic puts them in the
# dynamic symbol table for dlsym(RTLD_DEFAULT).  Keep this list in sync
# with ios-shell/App/RuntimeBridge.swift.
PS_IOS_SYMBOLS="
ps_ios_start ps_ios_started ps_ios_set_surface ps_ios_set_layout
ps_ios_set_pad ps_ios_set_touch ps_ios_set_paused
ps_ios_memory_warning ps_ios_save_on_leave ps_ios_writes_pending
ps_ios_set_resolution_scale ps_ios_extract_wua
"
FORCE_KEEP=()
for s in $PS_IOS_SYMBOLS; do FORCE_KEEP+=(-u "_$s"); done
# Registration table globals (weak-empty in spike, strong in finale).
for s in g_recomp_funcs g_recomp_func_count g_recomp_imports \
         g_recomp_import_count g_recomp_entry_point; do
  FORCE_KEEP+=(-u "_$s")
done

GAME_OBJECTS=()
if [ -n "${GAME_OBJ_DIR:-}" ]; then
  [ -d "$GAME_OBJ_DIR" ] || fail "GAME_OBJ_DIR not found: $GAME_OBJ_DIR"
  # shellcheck disable=SC2207
  GAME_OBJECTS=($(find "$GAME_OBJ_DIR" -name '*.o' -type f | sort))
  [ "${#GAME_OBJECTS[@]}" -gt 0 ] || fail "no .o files in $GAME_OBJ_DIR"
  echo "==> ${#GAME_OBJECTS[@]} game object(s) (local only, never uploaded)"
fi
REG_OBJECTS=()
if [ -n "${REGISTRATION_O:-}" ]; then
  [ -f "$REGISTRATION_O" ] || fail "REGISTRATION_O not found"
  REG_OBJECTS=("$REGISTRATION_O")
fi

# Every generated .tbd, passed explicitly: no SDK, no -syslibroot
# search into anything Apple-provided.
# shellcheck disable=SC2207
TBDS=($(find "$STUBS_DIR" -name '*.tbd' -type f | sort))
[ "${#TBDS[@]}" -gt 0 ] || fail "no .tbd stubs under $STUBS_DIR"

WORK="$(mktemp -d "${TMPDIR:-/tmp}/colorsplash-finale.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
APP_DIR="$WORK/Payload/${APP_NAME}.app"
mkdir -p "$APP_DIR" "$(dirname "$OUT_IPA")"

echo "==> Final link (arm64, iOS $DEPLOYMENT_TARGET)"
"$LD64_LLD" \
  -arch arm64 \
  -platform_version ios "$DEPLOYMENT_TARGET" "$DEPLOYMENT_TARGET" \
  -e _main \
  -dead_strip \
  -export_dynamic \
  -ObjC \
  "${FORCE_KEEP[@]}" \
  -map "$WORK/link-map.txt" \
  -o "$APP_DIR/$APP_NAME" \
  "$PARTIAL_O" \
  "${REG_OBJECTS[@]}" \
  "${GAME_OBJECTS[@]}" \
  "${TBDS[@]}"

# Link-map sanity: bridge + table symbols must have survived.
for s in $PS_IOS_SYMBOLS; do
  grep -q "_$s" "$WORK/link-map.txt" \
    || fail "_$s missing from link map -- force-keep failed"
done
echo "==> Link map OK (ps_ios_* present); map kept at $WORK/link-map.txt until exit"

echo "==> Assembling ${APP_NAME}.app"
cp "$INFO_PLIST" "$APP_DIR/Info.plist"
printf 'APPL????' > "$APP_DIR/PkgInfo"
# No _CodeSignature, no embedded entitlements: unsigned by design.
# increased-memory-limit only survives ESign signing if the
# provisioning profile authorizes it (docs/FINALE_WINDOWS.md).

case "$OUT_IPA" in /*) ;; *) OUT_IPA="$(pwd)/$OUT_IPA" ;; esac
rm -f "$OUT_IPA"
echo "==> Zipping $OUT_IPA"
if command -v zip >/dev/null 2>&1; then
  (cd "$WORK" && zip -qr "$OUT_IPA" Payload)
else
  python3 - "$WORK" "$OUT_IPA" <<'PY'
import pathlib, sys, zipfile
work, out = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2])
with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as z:
    for p in sorted((work / "Payload").rglob("*")):
        if p.is_file():
            z.write(p, p.relative_to(work))
PY
fi
[ -f "$OUT_IPA" ] || fail "IPA was not created"
ls -lh "$OUT_IPA"
cat <<EOF
Done: $OUT_IPA (UNSIGNED; contains recompiled game code if game
objects were linked -- never distribute or upload it).

Next, manual ESign step on the iPhone:
  1. Copy the IPA to the phone (Files app / local transfer only).
  2. ESign -> import IPA -> sign with your standard certificate
     (bundle id must match the provisioning profile if explicit;
     do not strip entitlements the profile authorizes).
  3. Install, launch, import your Europe .wua in-app for assets.
EOF
