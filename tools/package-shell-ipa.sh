#!/usr/bin/env bash
# Package the iOS SHELL as an unsigned IPA for sideload testing.
#
# What this contains: only our own Swift shell (dump-import UI, controller
# mapping, touch GamePad surface, lifecycle handling). NO game code, NO
# game assets, NO dump, no keys. Game files are never baked in here:
# Tiago's own EUR dump is added only at the finale, on a Mac he controls,
# where the game code is precompiled and linked in; assets then import
# on-device. See README.md, "The finale flow".
#
# The IPA is UNSIGNED on purpose. Sign it with your own free Apple ID at
# install time (iloader / Sideloadly / SideStore from Windows). Free-ID
# signing lasts 7 days and allows 3 sideloaded apps at once.
#
# Runs on macOS (GitHub-hosted macos-latest runner, or any Mac with Xcode).
# Output: dist/ColorSplashShell-unsigned.ipa
set -euo pipefail

APP_NAME="ColorSplashShell"
BUNDLE_ID="dev.colorsplash.shell"
DEPLOYMENT_TARGET="17.0"
TARGET="arm64-apple-ios${DEPLOYMENT_TARGET}"

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"

fail() { echo "ERROR: $*" >&2; exit 1; }

command -v xcrun >/dev/null 2>&1 || fail "xcrun not found — this script needs macOS with Xcode."
SDK_PATH="$(xcrun --sdk iphoneos --show-sdk-path)" \
  || fail "iphoneos SDK not found — install Xcode."
[ -d "$SDK_PATH" ] || fail "iphoneos SDK path does not exist: $SDK_PATH"

shopt -s nullglob
SWIFT_SOURCES=(ios-shell/App/*.swift)
[ "${#SWIFT_SOURCES[@]}" -gt 0 ] || fail "no Swift sources in ios-shell/App/"
[ -f ios-shell/Resources/Info.plist ] || fail "ios-shell/Resources/Info.plist missing"

BUILD_DIR="$(mktemp -d "${TMPDIR:-/tmp}/colorsplash-shell.XXXXXX")"
trap 'rm -rf "$BUILD_DIR"' EXIT

APP_DIR="$BUILD_DIR/Payload/${APP_NAME}.app"
mkdir -p "$APP_DIR" dist

echo "==> Compiling shell (${#SWIFT_SOURCES[@]} Swift files) for $TARGET"
# Frameworks match the shell's imports: SwiftUI, UIKit, Foundation,
# GameController, MetalKit (+Metal), CoreGraphics, UniformTypeIdentifiers,
# Combine, AVFoundation (audio session), QuartzCore (CAMetalLayer),
# SafariServices (electronic manual), CoreHaptics (controller rumble).
# -parse-as-library because the app entry point uses @main.
# The ps_ios_* runtime bridge is resolved via dlsym (RuntimeBridge.swift)
# so this shell-only link needs no runtime archive; the finale link must
# force-keep the ps_ios_* symbols (see RuntimeBridge.swift).
xcrun --sdk iphoneos swiftc \
  -O \
  -parse-as-library \
  -sdk "$SDK_PATH" \
  -target "$TARGET" \
  -module-name "$APP_NAME" \
  -framework SwiftUI \
  -framework UIKit \
  -framework Foundation \
  -framework GameController \
  -framework MetalKit \
  -framework Metal \
  -framework CoreGraphics \
  -framework UniformTypeIdentifiers \
  -framework Combine \
  -framework AVFoundation \
  -framework QuartzCore \
  -framework SafariServices \
  -framework CoreHaptics \
  -o "$APP_DIR/$APP_NAME" \
  "${SWIFT_SOURCES[@]}"

echo "==> Assembling ${APP_NAME}.app"
cp ios-shell/Resources/Info.plist "$APP_DIR/Info.plist"
printf 'APPL????' > "$APP_DIR/PkgInfo"

# Sanity: the plist must name this executable and bundle id, or iOS and
# sideloaders will reject the bundle.
plutil -lint "$APP_DIR/Info.plist" >/dev/null \
  || fail "Info.plist failed plutil -lint"
PLIST_EXEC="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$APP_DIR/Info.plist")" \
  || fail "Info.plist has no CFBundleExecutable"
[ "$PLIST_EXEC" = "$APP_NAME" ] \
  || fail "CFBundleExecutable is '$PLIST_EXEC', expected '$APP_NAME'"
PLIST_ID="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP_DIR/Info.plist")" \
  || fail "Info.plist has no CFBundleIdentifier"
[ "$PLIST_ID" = "$BUNDLE_ID" ] \
  || fail "CFBundleIdentifier is '$PLIST_ID', expected '$BUNDLE_ID'"

# Strip any ad-hoc signature the linker added: this IPA is unsigned by
# design and gets signed with the user's own Apple ID at install time.
# No entitlements are embedded in the shell build (it needs none; the
# finale build decides increased-memory-limit with its provisioning).
codesign --remove-signature "$APP_DIR/$APP_NAME" 2>/dev/null || true
rm -rf "$APP_DIR/_CodeSignature"

echo "==> Verifying binary"
file "$APP_DIR/$APP_NAME"
lipo -info "$APP_DIR/$APP_NAME"
lipo -info "$APP_DIR/$APP_NAME" | grep -q 'arm64' \
  || fail "binary is not arm64"

IPA_PATH="dist/${APP_NAME}-unsigned.ipa"
rm -f "$IPA_PATH"
echo "==> Zipping $IPA_PATH"
(cd "$BUILD_DIR" && zip -qr "$REPO_ROOT/$IPA_PATH" Payload)
[ -f "$IPA_PATH" ] || fail "IPA was not created"

echo "==> IPA contents"
unzip -l "$IPA_PATH"
ls -lh "$IPA_PATH"
echo "Done: $IPA_PATH (unsigned shell only — no game code/assets inside)."
echo "Sign + install with your free Apple ID via iloader/Sideloadly/SideStore."
