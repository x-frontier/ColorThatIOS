# iOS shell (Phase 1b)

SwiftUI + Metal shell for the future iOS app. It contains and runs no game
code; the finale build statically links the Paint Splash runtime plus game
code recompiled on the builder's Mac from their own dump (see
`../README.md`, "The finale flow").

## What's real now

- `App/GameDump.swift` — dump model + validation: folder layout
  (`code/content/meta` + `code/main.rpx`) or `.wua`, `meta/meta.xml`
  title/version parsing (Europe v0 expected, warns on mismatch),
  security-scoped bookmark persistence. Advisory only; the finale
  `main.rpx` SHA-256 check is authoritative.
- `App/GameSession.swift` — import staging into the container (off-main
  copy), session states, scenePhase pause/resume + save-on-leave,
  memory-warning response, AVAudioSession playback category, bridge
  callback handling (rumble/manual/mic/fatal/log).
- `App/RuntimeBridge.swift` — Swift side of the `ps_ios_*` C bridge
  (`runtime/src/ios/ios_bridge.h` in the Paint Splash patch). Symbols
  are resolved with `dlsym(RTLD_DEFAULT)` so the shell builds/runs
  standalone without the runtime archive; the finale link must
  force-keep the `ps_ios_*` symbols (see the file header).
- `App/ContainerLayout.swift` — Application Support layout
  (Game/Saves/Config/Cache/Work) + Documents/Exports for Files sharing.
- `App/ControllerManager.swift` — GameController discovery + Wii U pad
  button/stick mapping (VPAD bits for `ps_ios_set_pad`) and rumble
  playback via controller haptics.
- `App/GamePadTouchModel.swift` — touch GamePad layout modes and
  normalised 854x480 coordinate conversion.
- `App/ContentView.swift` — document-picker import (folder or `.wua`),
  validation warnings, touch surface forwarded to `ps_ios_set_touch`,
  controller snapshots forwarded to `ps_ios_set_pad`, layout +
  resolution-scale pickers, electronic-manual sheet.
- `App/MetalSurfaceView.swift` — CAMetalLayer-backed surface handed to
  the runtime via `ps_ios_set_surface`/`ps_ios_set_layout` (TV +
  GamePad rects per layout mode). Dark background until the runtime
  presents into it.

## Try it (requires a Mac with Xcode)

1. Create a new Xcode iOS App project (SwiftUI lifecycle), deployment
   target iOS 17 or later.
2. Replace its sources with `App/*.swift` from this folder.
3. Merge `Resources/Info.plist` values (document types, Files sharing,
   game-controller support) and review `Resources/App.entitlements`
   before enabling any entitlement — increased memory limit needs a
   provisioning profile that allows it; extended virtual addressing
   requires a paid account and must not be required (free-ID design).
4. Set your own bundle identifier and signing team; run on your device.

Authored without a Mac: CI typechecks these sources against the iOS 17
SDK (`.github/workflows/ios-shell-check.yml`), but nothing has run on a
device yet.

CI note (2026-12-29): shell check and toolchain check pass on GitHub
macOS runners. The first shell-IPA and upstream macOS runs were cancelled
before starting because no hosted macOS arm64 runner was acquired
(capacity), not because of a code failure; pushing this note retriggers
the shell IPA workflow.
