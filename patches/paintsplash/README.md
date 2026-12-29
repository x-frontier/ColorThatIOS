# Paint Splash iOS patches

Patches against upstream [SomeComputerGuy/paintsplash](https://github.com/SomeComputerGuy/paintsplash)
at pinned commit `34b382e` (full: `34b382eccb42755fbb7ba4f18edaa18c7f03ecf0`).
Upstream is MPL-2.0; these modifications to its files stay MPL-2.0.
No SplashComp/NativeU code. No game code/assets/keys anywhere.

## 0001-ios-runtime-target.patch

- `CMakeLists.txt`: new `PAINTSPLASH_IOS` option + fourth branch
  (before desktop), modelled on desktop/Android shapes.
- `cmake/ios.cmake` (new): static `paintsplash_runtime` library for
  arm64-apple-ios. SDL3 3.4.22 static, MoltenVK 1.4.2 iOS static slice,
  Vulkan-Headers/volk 1.4.370.0, glslang/VMA/libarchive pins as upstream.
  **Excluded by design:** embedded LLVM/device recompilation (iOS W^X),
  self-updater, FFmpeg, desktop main/menu UI.
- `runtime/src/recomp/target.h`: `arm64-apple-ios<ver>` triple beside
  the macOS one (for the finale host tool / ops bitcode).
- `runtime/src/ios/movie_videotoolbox.cpp` (new): VideoToolbox decision
  stub satisfying the `MovieDecoder` seam; `open()` returns nullptr
  until the Phase 3 VTDecompressionSession implementation.
- `runtime/src/ios/static_recomp_table.cpp` (new): weak empty
  `g_recomp_funcs`/`g_recomp_imports` so the runtime links in CI with
  no game code; the finale's generated registration unit (from the
  builder's own dump, on a Mac they control) provides strong symbols.
- `runtime/src/vk/vk_draw.cpp`: geometry-shader rect gap is now logged
  once instead of silent, with the vertex-shader expansion design noted
  at the exact feature gate. **Not yet implemented** — rect draws still
  vanish on Metal until Phase 3.

Verify: `git apply --check patches/paintsplash/0001-ios-runtime-target.patch`
against a clean `34b382e` tree (verified locally 2026-12-29).

CI: `.github/workflows/ios-runtime-build.yml` checks out upstream
pinned, applies patches, and compile-checks `paintsplash_runtime` on
macos-latest with `cmake/ios.toolchain.cmake`. Expected first failures,
in rough order: SDL3 iOS configure under the minimal toolchain
find-root modes; desktop/Android-shared sources assuming non-iOS APIs
(platform.cpp `__APPLE__` paths are macOS-flavoured); missing glslc on
the runner; archive/libarchive cross-compile quirks. Each is a
compile/configure fix, not a redesign — but none is proven until the
workflow runs green.
