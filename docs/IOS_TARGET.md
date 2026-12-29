# iOS target plan — Paint Splash runtime for arm64-apple-ios

Date: 2026-12-29. Status: plan + toolchain stub, **untested** (no Mac, device
build, or dump available in the authoring environment). Target device:
iPhone 13 (A15, 4 GB RAM, 128 GB storage) on iOS 27.2.1 (build 24B156).
Deployment target stays low (iOS 17.0 in the shell check; MoltenVK 1.4.2
needs iOS 15+) — nothing here needs 27.x APIs, and a lower floor keeps the
build usable on other devices later.

Upstream reference: Paint Splash at commit `34b382e` (2026-12-28),
read-only audit in `docs/AUDIT.md`. This document is the Phase 2 design for
adding an iOS platform target to that codebase (MPL-2.0; modifications to
upstream files stay MPL-2.0).

## Shape of the target

Upstream CMake currently branches: Android / desktop (Windows, Linux,
macOS via `cmake/desktop.cmake`) / Linux-only `recomp_llvm` host tool /
fatal error otherwise. The iOS target is a **fourth branch**, modelled on
the desktop branch with the Android branch's "library inside an app shell"
shape:

- Runtime builds as a static library (`libpaintsplash_runtime.a`) plus the
  precompiled game objects (Phase 1b output), linked into the SwiftUI shell
  app. No embedded LLVM, no JITLink, no self-updater.
- `PAINTSPLASH_TARGET_IOS` define; target triple
  `arm64-apple-ios<deployment-target>` added beside the existing
  `arm64-apple-macosx<ver>` handling in `runtime/src/recomp/target.h`, and
  `ops.c` bitcode compiled for that triple with the iOS sysroot
  (generalising `paintsplash_macos_recomp()` in `cmake/macos.cmake`).
- Generated registration unit fills `g_recomp_funcs` / `g_recomp_imports`
  from statically linked symbols, replacing `loader.cpp`'s JITLink step.

## Toolchain stub

`cmake/ios.toolchain.cmake` in this repo is a minimal, original stub:
sets `CMAKE_SYSTEM_NAME=iOS`, `arm64` architecture, deployment target,
sysroot via `xcrun --sdk iphoneos`, and find-root modes so FetchContent
dependencies cross-compile instead of picking up host libraries. It is a
starting point to validate on a Mac/CI, not a proven toolchain file.
Intended configure (on a Mac or GitHub macOS runner, no game code):

```sh
cmake -S . -B build/ios -G Ninja -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_TOOLCHAIN_FILE=cmake/ios.toolchain.cmake \
  -DPAINTSPLASH_IOS=ON -DGLSLC=/path/to/glslc
ninja -C build/ios paintsplash_runtime
```

(`PAINTSPLASH_IOS` does not exist upstream yet — adding the branch is the
Phase 2 work. Until then CI builds the upstream macOS target instead; see
`.github/workflows/upstream-macos-build.yml`.)

## Dependencies to pin (match upstream, iOS variants where needed)

Versions below are what upstream already fetches/pins; the iOS target
reuses them so behaviour matches the macOS build as closely as possible.

| Dependency | Pin | iOS notes |
|---|---|---|
| SDL3 | 3.4.22 (tarball, static) | Upstream desktop fetches it; SDL3 supports iOS (UIKit, Metal view, GameController, audio). Needs `SDL_MAIN_HANDLED`/shell-owned main loop decision: SwiftUI shell owns the app lifecycle, SDL runs its event loop on a thread or via `SDL_RunApp` — decide in Phase 2 spike. |
| MoltenVK | 1.4.2, **iOS** tarball (`MoltenVK-ios.tar`) instead of upstream's `MoltenVK-macos.tar` | Static XCFramework slice `ios-arm64/libMoltenVK.a` preferred (no dynamic framework signing/rpath issues). MoltenVK 1.4.2 needs iOS 15+. Note: Khronos deprecated MoltenVK in late 2026 in favour of KosmicKrisp, but KosmicKrisp has no iOS build — MoltenVK remains the only Vulkan-on-iOS option. Sources: <https://github.com/kiddreads/eden-ios/blob/HEAD/docs/MOLTENVK.md>, <https://mediacoding.dev/library/moltenvk-deprecated-kosmickrisp> |
| Vulkan-Headers / volk | vulkan-sdk-1.4.370.0 | volk must load MoltenVK statically (`VK_NO_PROTOTYPES` already set upstream; link `libMoltenVK.a` + Metal/Foundation/QuartzCore/CoreGraphics/IOSurface/UIKit frameworks). |
| glslang | 16.7.0 | Runtime GLSL→SPIR-V as upstream; pure CPU work, fine on iOS. |
| VulkanMemoryAllocator | v3.5.0 | Header-only; Vulkan 1.1 config already set upstream. |
| libarchive / xz | v3.8.12 / v5.8.5 | Mod-pack archives; cross-compile via FetchContent with toolchain file. Could be deferred (mods off in v1) to shrink the first build. |
| FFmpeg | 9.1 upstream (desktop, shared, LGPL) | **Decision: VideoToolbox first** (below). |
| LLVM | 23.1.8 | Build-Mac only (host tool + ops bitcode). **Not** in the iOS app. |
| fmt / zstd / LZMA SDK | vendored upstream | No change. |
| glslc | host tool (shaderc / Android NDK) | Build-time only, compiles runtime's own shaders to SPIR-V headers. |

## Geometry-shader rect fix (the known MoltenVK gap)

Problem (AUDIT §4.1): rect-primitive draws (GX2 topology `0x11`) expand
quads in a generated geometry shader (`rect_gs_module` in `vk_draw.cpp`);
pipeline creation returns `nullptr` when `geometryShader` is unavailable,
so on Metal those draws vanish.

Design (preferred): **vertex-shader expansion with indexed quads**.

- When the device lacks geometry shaders, rect draws switch to a dedicated
  pipeline: primitive topology becomes triangle list, index buffer is a
  pre-generated pattern (each rect = 4 vertices → 2 triangles), and the
  vertex shader derives the corner from `gl_VertexIndex % 4` plus the
  rect's origin/extent attributes already present in the vertex data.
  This keeps everything on-GPU, no per-draw CPU work, and reuses the
  existing shader-translation path (the rect VS variant is generated
  alongside the current GS variant in the same code).
- Fallback if attribute layout makes VS expansion awkward: CPU-side quad
  expansion into a streaming vertex buffer at draw-record time. Simpler to
  get correct, costs CPU + upload bandwidth per rect batch; rect counts in
  Color Splash UI/2D are modest, so this is an acceptable v1.
- Compute pre-pass: rejected for v1 (synchronisation complexity, no need
  at native 30 fps / ≤720p on A15).
- Gate on `features.geometryShader` exactly where upstream already checks
  it, so desktop/Android behaviour is unchanged; only the
  `nullptr` path gains a real pipeline. Add a CI-visible unit test around
  the index-pattern generation if the code shape allows.

Also verify during Phase 2: stream-out/transform-feedback usage in Color
Splash (Metal lacks TF; check whether upstream already emulates in
shaders), and keep timestamp-query/interpolation features off on iOS.

## Movies: FFmpeg vs VideoToolbox decision

**Decision: VideoToolbox for v1; FFmpeg only if a codec gap appears.**

- Upstream desktop uses FFmpeg 9.1 shared libs (h264/webp/aac) under LGPL.
  On iOS that means static/framework FFmpeg with LGPL relinking
  obligations inside a sideloaded, personally built app — legally doable
  for personal builds, but build complexity (cross-compiling FFmpeg for
  arm64-apple-ios) and app size argue against it for v1.
- Color Splash movies are H.264-class content; VideoToolbox
  (`VTDecompressionSession`) decodes H.264 natively with zero bundle cost,
  and AVFoundation covers AAC audio. WebP stills (if used) can go through
  ImageIO or the vendored decoders.
- Risk: exact movie container/codec details are unverified until the dump
  is inspected on the build Mac. If VideoToolbox can't handle a stream,
  fall back to a minimal static FFmpeg (h264/aac only, `--disable-everything`
  style) and accept the LGPL source-offer bookkeeping in NOTICE.md.

## Entitlements and the 4 GB iPhone 13

Design targets (from README): native 30 fps, ≤720p render scale, no frame
interpolation, one-screen layout, plain saves first.

- `com.apple.developer.kernel.increased-memory-limit` = true. Raises the
  jetsam resident limit; Apple documents it as iOS 15+ and requiring the
  app to still behave if extra memory isn't granted
  (<https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.developer.kernel.increased-memory-limit>).
  It must be in the signed entitlements **and** enabled on the App ID, and
  some sideloaders strip it by default with a free Apple ID (SideStore
  reportedly does; a one-time App ID fix via a helper app exists) — verify
  headroom on device after install and treat "entitlement stripped" as a
  diagnosable state, not a crash mystery
  (<https://www.armgit.com/armgit/NX2Apple/blob/main/ENTITLEMENTS.md>).
- `com.apple.developer.kernel.extended-virtual-addressing`: **do not
  require**. Free Apple IDs cannot provision it. Guest-memory mapping must
  fit the default VA space; verify the runtime's `mmap` strategy on device
  early (AUDIT §5) — this is the entitlement most likely to bite.
- No JIT-related entitlements, no debugger tricks: static recompilation is
  the whole point.
- Backgrounding: pause GPU submission + guest threads on
  `scenePhase`/lifecycle notifications, resume without device loss;
  memory-pressure handler drops shader/pipeline caches before jetsam does
  it for us. Save states gated by measured headroom
  (`os_proc_available_memory`), off by default on 4 GB.
- Storage: 128 GB device; dump import (several GB) + extraction + shader
  cache fits comfortably. Import via document picker into the app
  container; security-scoped URLs are not a long-lived game directory.

## iOS 27.2.1-specific notes (Tiago's device)

- Deployment target stays at iOS 17.0 for the shell/runtime; 27.2.1 is
  simply the test OS. Nothing in the design needs 27.x APIs.
- Sideloading on 27.2: SideStore reportedly runs on iOS 27 up to 27.3.1,
  with a known 27.2 bug where a Shortcuts automation that refreshes apps
  can fail if the phone hasn't been unlocked recently — so don't rely on
  unattended Shortcut refresh on this device; refresh manually in
  SideStore or re-sign from Windows with iloader
  (<https://libshortcut.com/blog/install-ipa-with-sidestore/>).
- The late-Dec-2026 Apple sign-in breakage (`-20970`/`-29004`) affects
  SideStore's in-app sign-in regardless of iOS version; iloader 2.4.8 from
  Windows is the currently-working signer. Re-check at install time; see
  `docs/BUILD_WITHOUT_MAC.md`.

## Phase 2 spike order

1. Toolchain stub validated in CI: configure a trivial CMake target for
   arm64-apple-ios on a GitHub macOS runner (no upstream code yet).
2. SDL3 + MoltenVK static link smoke test in the shell (clear screen via
   Vulkan through MoltenVK on the runner's simulator build; device build
   compile-only).
3. Upstream runtime branch: `PAINTSPLASH_IOS` CMake branch compiling the
   runtime library (excluding updater, FFmpeg, Android/desktop backends)
   in CI.
4. Geometry-shader rect pipeline (VS expansion) behind the existing
   feature gate, with desktop behaviour unchanged.
5. Lifecycle/filesystem/audio-session platform layer; dump import.
6. Only then: link precompiled game objects (Phase 1b, Mac Tiago controls)
   and boot to title on the iPhone 13.


## Phase 2+3 groundwork status (2026-12-29)

Done in-repo (source only, no game code):

- Shell IPA proven on Tiago's iPhone 13 (iOS 27.2.1): sideload, `.wua`
  import/staging, touch strip, layout modes. Controller readout test
  still pending Tiago.
- Spike 2 authored: `spikes/sdl3-moltenvk/` (SDL3 3.4.22 + MoltenVK
  1.4.2 iOS static + volk/headers 1.4.370.0) with workflow
  `ios-sdl3-moltenvk-spike.yml`. **Not yet run in CI** — workflow files
  cannot be pushed via the GitHub connector (403 workflows permission)
  and await web-UI creation.
- Spike 3 authored as patches: `patches/paintsplash/0001-ios-runtime-target.patch`
  against upstream `34b382e` (`git apply --check` verified locally):
  `PAINTSPLASH_IOS` branch, `cmake/ios.cmake` static runtime (no LLVM,
  no JIT, no updater, no FFmpeg), iOS target triple, VideoToolbox stub,
  weak static recomp table. Workflow `ios-runtime-build.yml` authored,
  also awaiting web-UI creation; runtime compile is **unproven**.
- Spike 4 (rect pipeline): design only, logged at the feature gate.
  Rect draws still vanish on Metal until VS expansion lands.
- Spike 5/6 (lifecycle/filesystem/entry wiring, finale objects,
  boot-to-title): not started; finale still needs a Mac Tiago controls
  and his own EUR v0 dump hash-verified there.

Likely first CI failures: SDL3 iOS configure under the minimal toolchain
find-root modes; macOS-flavoured `__APPLE__` paths in platform/shared
sources; glslc availability; libarchive cross-compile. Targets unchanged:
iPhone 13 4 GB, native 30 fps, ≤720p, no interpolation.
