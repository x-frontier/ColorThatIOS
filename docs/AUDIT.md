# Phase 0 Audit — Paint Splash as the base for a native iOS port

Date: 2026-12-29. Method: read-only inspection of a shallow clone of
[SomeComputerGuy/paintsplash](https://github.com/SomeComputerGuy/paintsplash)
at commit `34b382e` (2026-12-28), plus its README/BUILD/FEATURES docs.
Nothing was built or run; no game files were involved. All file references
below are paths inside that repository.

## 1. What Paint Splash is

A native port of *Paper Mario: Color Splash* for Android, Windows, Linux and
macOS (Apple silicon, macOS 13.3+), currently in beta. It runs the game's own
code translated for the host CPU — a static-recompilation lineage descending
from ZeldaWWHDRecomp (MPL-2.0), its Android port, and Cemu (MPL-2.0, vendored
GPU address library + Latte shader decompiler in `runtime/third_party/cemu`).

- **Licence:** MPL-2.0 (`LICENSE`). Licence-clean to fork; modified files
  stay MPL-2.0 with source availability.
- **Game input:** your own decrypted `.wua` archive, or a decrypted folder
  (`code/`, `content/`, `meta/`) on computers. USA, Europe and Japan all
  supported, pinned to exact releases (USA/JP v16, EU v0) verified by
  SHA-256 of `code/main.rpx`. No keys or firmware needed (decrypted dump).
- **Features already done:** one-screen (Off-TV) and two-screen GamePad
  layouts, level map on second screen, touch controls with layout editor,
  controllers, keyboard/mouse, resolution scaling 0.5x–4x, native 30/60 fps
  plus frame interpolation, save states, save backups, mods/cheats,
  graphic-pack support. Played-on devices include Pixel 10/11 and AYN Thor;
  macOS build exists but had "no reports yet" in the README.
- **Size:** ~212 C++ and ~306 header files in the runtime tree (plus vendored
  code and ~88 Java files for the Android shell).

## 2. Build system and dependencies

- **CMake** (≥3.20), C11 / C++20. **Clang is mandatory** — the recompiled
  game code relies on `musttail` and `preserve_most` calling conventions
  (top of `CMakeLists.txt`, `cmake/desktop.cmake`). Xcode's clang qualifies
  in principle; upstream macOS builds use Homebrew clang 23 for the
  instruction-semantics bitcode (see §3).
- **SDL3 3.4.22** (static, Zlib) on desktop for window/input/audio; the
  macOS path already creates an SDL Metal view and a
  `VK_EXT_metal_surface` Vulkan surface (`runtime/src/desktop/windows.cpp`,
  despite the filename, contains the `__APPLE__` implementation).
- **Vulkan renderer** (`runtime/src/vk/`, ~22k lines with GX2 layer):
  volk loader, Vulkan Memory Allocator, glslang for GLSL→SPIR-V.
  On macOS it bundles **MoltenVK 1.4.2** (`cmake/macos.cmake`) — i.e. the
  renderer already runs on Metal through MoltenVK on Apple silicon.
- **FFmpeg 9.1** (LGPL-2.1+, shared libs, h264/webp/aac decoders only,
  `cmake/ffmpeg.cmake`) for movie playback on desktop. On iOS this needs a
  static/framework build with LGPL relinking considerations, or replacement
  with VideoToolbox for H.264. Open question, not a blocker.
- **LLVM 23.1.8** — the on-device recompiler (see §3). In the iOS model this
  moves to the build Mac and leaves the app entirely.
- Vendored/fetched: fmt (MIT), zstd (BSD), LZMA SDK (public domain),
  libarchive + xz (BSD/0BSD, mod-pack archives), Cemu pieces (MPL-2.0).
  Android-only: AAudio, Mesa Turnip driver, libadrenotools — all irrelevant
  on iOS and excluded.
- **Self-updater** downloads and installs new versions (`runtime/src/update.cpp`,
  desktop `updater.cpp`). Must be disabled/removed on iOS (App Store rules
  and signing); updates mean rebuilding/re-signing on the Mac.

## 3. The critical issue: on-device recompilation vs iOS W^X

Paint Splash's model on every platform today:

1. First launch: the app extracts your dump and **recompiles the game's
   PowerPC code on the device** with an embedded LLVM 23.1.8
   (`cmake/device_recomp.cmake` links `orcjit jitlink orcshared
   orctargetprocess executionengine`; `runtime/src/recomp/compile.cpp`
   emits object files into a code cache; README: "several minutes, or up to
   half an hour on a slow device").
2. Every launch: **LLVM ORC/JITLink links those objects into executable
   memory** and fills the function/import tables
   (`runtime/src/recomp/loader.h/.cpp`, `runtime/include/recomp_table.h`).
   Target triples are already Apple-aware: `arm64-apple-macosx<ver>` for
   macOS (`runtime/src/recomp/target.h`), with the instruction-semantics
   file `ops.c` precompiled to LLVM bitcode for that triple
   (`cmake/macos.cmake: paintsplash_macos_recomp`).

**This cannot run in a normally signed iOS app.** iOS forbids writable+
executable memory and executing code that wasn't in the signed bundle
(W^X / code-signing enforcement). The debugger-attach JIT workaround used by
iOS emulators would be fragile, per-launch, and pointless here because a
better model exists:

### The build-on-Mac, precompiled model (recommended)

Paint Splash already contains the seed of it: a standalone host tool,
`runtime/tools/recomp_llvm.cpp`, which runs the same `compile_game()` and
writes object files to a directory. Today CMake only builds it on Linux
(the final `elseif` branch of `CMakeLists.txt`), targeting aarch64.

Phase 1 work to make it the iOS pipeline:

- Build `recomp_llvm` as a macOS host tool (Apple Silicon Mac, Homebrew
  LLVM 23.1.8 + clang 23, mirroring `docs/BUILD.md` Mac instructions).
- Add an iOS target triple: `arm64-apple-ios<deployment-target>` in
  `target.h` (new `PAINTSPLASH_TARGET_IOS` define), and compile `ops.c`
  bitcode for that triple with the iOS SDK sysroot (generalising
  `paintsplash_macos_recomp()`).
- Emit Mach-O objects and **link them statically** into the iOS app. Replace
  `loader.cpp`'s JITLink step with a generated registration unit that fills
  `g_recomp_funcs` / `g_recomp_imports` from linked symbols at startup. The
  runtime already consumes plain tables (`core.cpp`, `main.cpp`), so the
  seam is clean.
- The iOS app then contains **no LLVM, no JITLink, no code generation** —
  just runtime + recompiled game code, signed as one bundle. Normal signing
  (free or paid team) works; no JIT enabler, no debugger tricks.
- Game *assets* are still supplied at runtime: the user imports their
  decrypted `.wua`/folder into the app container (Files/document picker),
  exactly as the Android/desktop builds load it. Only code is baked in.
- Consequence: the built app contains Nintendo's recompiled code and must
  never be distributed. Each user builds on their own Mac from their own
  dump (BotWRecomp/KartPad model). Updates = rebuild.

Shader compilation at runtime is fine on iOS: Latte shaders are decompiled
to GLSL, compiled to SPIR-V by glslang, and translated to MSL by MoltenVK's
SPIRV-Cross — all data, no executable-memory generation. A persistent
SPIR-V/pipeline cache already exists (`vk_spirv_cache.cpp`).

## 4. Vulkan → MoltenVK on iOS: feature audit

The renderer is unusually MoltenVK-friendly already, because macOS forced it:

- **Vulkan 1.1** baseline (`VK_API_VERSION_1_1` in `vk_device.cpp`, VMA
  configured for 1.1). MoltenVK on iOS supports this.
- **`VK_KHR_portability_subset` is explicitly enabled when present**, and
  every optional device feature is gated on availability
  (`vk_device.cpp` ~line 1444: features are copied from `avail`, never
  forced). Extensions beyond swapchain are all optional
  (sampler-mirror-clamp, load-store-op-none, present-id/wait, float16).
- **Graceful degradation exists** for: dual-source blend, independent blend,
  logic ops (dropped with a log), wide lines, cube-array textures (clamped
  to 6 layers), depth clamp (emulated variant shader), occlusion queries
  (game gets a constant), BC texture compression ("no (unpacked)" fallback).
  Note: BC formats are supported on A14+/M1-class Apple GPUs via MoltenVK
  in many cases, but the unpacked fallback covers older chips at a memory
  cost.

Known MoltenVK/Metal gaps that need work:

1. **Geometry shaders — the main one.** Rect-primitive draws
   (topology `0x11`) use a generated geometry shader to expand quads
   (`vk_draw.cpp` `rect_gs_module`, ~line 2305; pipeline creation returns
   `nullptr` when `geometryShader` is unavailable, ~line 2411). Metal has
   no geometry shaders, so on iOS those draws would silently vanish.
   Fix options: CPU-side quad expansion into an index/vertex buffer,
   vertex-shader expansion with `gl_VertexID`-style indexing, or a compute
   pre-pass. Bounded, well-isolated work — but must be done before the game
   looks right.
2. **Stream-out / transform feedback** (`gx2_streamout.cpp`, shader
   `streamoutBufferWriteMask` handling in `vk_draw.cpp`): Metal lacks TF;
   verify how much Color Splash actually uses it and whether the current
   Vulkan path already emulates it in shaders.
3. **Timestamp/occlusion queries** in profiling/interpolation paths:
   MoltenVK support is partial; these are optional features (frame
   interpolation, performance overlay) and can be disabled on iOS initially.
4. **Frame interpolation (reproj/LSFG)** uses compute + storage images and
   16-bit float shaders; keep it off for v1 (native 30 first), revisit later.
5. **Surface/present**: macOS uses `VK_EXT_metal_surface` over an SDL Metal
   view; iOS SDL3 provides the same. Present-mode/mailbox behaviour and
   ProMotion refresh pacing need on-device tuning.

Verdict: **MoltenVK first.** A direct-Metal renderer retarget would mean
rewriting ~22k lines of Vulkan/GX2 code for no licence or capability gain;
the SplashComp/NativeU Metal route is licence-unclear besides. Revisit only
if MoltenVK performance or the geometry-shader workaround proves inadequate.

## 5. Input, GamePad screen, audio, saves, dump loading

- **Input model:** host input is normalised into a Wii U GamePad state
  (`runtime/src/input.h`: buttons, sticks, touch position 0..1 on the
  GamePad screen, rumble pattern). Android touch and desktop mouse feed
  `set_touch()`; controllers are mapped with remapping + "easy buttons".
  Color Splash is touch-centric (painting, card selection, cutout tracing),
  so iOS needs: direct touch on the GamePad view, an on-screen control
  layout for one-screen mode, and GameController support (SDL3 covers
  MFi/Xbox/DualSense; gyro aiming is not a Color Splash feature, unlike
  Splatoon). iPad split layout (TV top / GamePad bottom) maps naturally;
  iPhone likely one-screen with a GamePad inset/toggle.
- **Audio:** AX HLE mixing (`runtime/src/hle/ax*.cpp`) feeding a simple
  48 kHz stereo s16 push interface (`audio_out.h`); desktop backend is SDL
  audio, Android is AAudio. SDL3 audio on iOS should work; AVAudioSession
  category/interruption handling (calls, silent switch, backgrounding)
  needs explicit care.
- **Saves:** game save, settings, and save states live in a data folder
  (`game/`, `save/`, `states/`, `settings/`; `folders.cpp`,
  `savestate.cpp` with zstd compression and a low-memory headroom guard).
  On iOS: app container Documents/Library, with Files-app visibility and
  export/import for backups. Save states are memory-hungry; gate them by
  device RAM.
- **Dump loading:** `.wua` reader with zstd blocks (`disc/wua.cpp`),
  extraction with progress, title-ID and hash checks (`game_check.cpp`).
  On iOS the dump must be copied into the container via document picker
  (security-scoped URLs don't survive as a long-lived game directory);
  budget ~several GB of storage and extraction time on first run.
- **Lifecycle:** desktop/Android assume the process keeps running. iOS
  backgrounding must pause GPU submission and guest threads cleanly, and
  resume without device loss — new work, modelled on BotWRecomp's known
  background-GPU gap. Memory pressure (jetsam) is the other iOS-specific
  risk: request the increased-memory-limit entitlement; design to fit
  without extended-virtual-addressing (paid-team only) if possible.
- **Guest memory:** the runtime maps guest memory with `mmap`
  (`platform.cpp`, `MAP_FIXED_NOREPLACE` on Linux/Android; Apple path
  exists for macOS). iOS VA limits make fixed-address reservations the
  thing to verify first on device; the macOS build working is encouraging
  but not proof.

## 6. Blockers, ranked

1. **No Apple Silicon Mac / Xcode / iOS device / game dump in this
   environment.** Phase 1+ cannot start or be tested here. (Linux x86_64
   VM, no Swift/Xcode.) This is the immediate blocker, not a technical one.
2. **Recompilation model change** (on-device JITLink → build-on-Mac static
   link). Well-understood, clean seam, but real work: host tool on macOS,
   iOS triple, ops bitcode, generated table registration, builder script.
3. **Geometry-shader rect expansion** under MoltenVK/Metal (§4.1).
4. **iOS platform layer**: CMake iOS target, SDL3 iOS, MoltenVK iOS
   framework, FFmpeg-vs-VideoToolbox decision, container filesystem,
   document-picker dump import, lifecycle/backgrounding, entitlements,
   signing with free vs paid team.
5. **Memory/thermal envelope** on phones: unknown until measured on device.
   Mitigations exist upstream (dynamic resolution, shadow quality, native
   30, low-memory profiles; it runs on 3 GB Android TV boxes with caveats).
6. **Upstream velocity**: Paint Splash is a fast-moving beta (commit on
   2026-12-28). Forking means tracking upstream or contributing the iOS
   target upstream — contributing is preferable if maintainers are open,
   but we have not contacted them (and won't without Tiago's go-ahead).

## 7. Verdict

**Build it as: Paint Splash fork + build-on-Mac precompilation + MoltenVK.**
Licence-clean (MPL-2.0), all three regions, GamePad/touch/saves already
solved, renderer already MoltenVK-proven on macOS. The iOS-specific work is
the precompiled-code pipeline, the platform layer, and the geometry-shader
workaround — weeks-to-months of part-time work for an experienced developer
to a playable slice, gated first on hardware access (Mac + device + dump).

Not recommended: direct-Metal rewrite (huge, no gain), SplashComp/NativeU
base (licence unclear), on-device recompilation with JIT enablers (fragile,
per-launch, unnecessary), emulation (not what was asked; MuffinEMU exists).

## 8. Next concrete step

Once Tiago confirms device + dump region + Mac access (README checklist):
on the Mac, build upstream Paint Splash for macOS and run it with his dump
to establish a known-good baseline; then Phase 1 spike — `recomp_llvm` as a
macOS host tool emitting `arm64-apple-ios` objects from his `main.rpx`, and
a minimal iOS app linking one generated module against the runtime tables to
prove the static-link seam. Everything before that is preparation; this
scaffold is that preparation.
