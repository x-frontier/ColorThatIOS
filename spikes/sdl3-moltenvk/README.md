# Spike: SDL3 + MoltenVK static link for arm64-apple-ios

Phase 2 spike 2 from `docs/IOS_TARGET.md`. Original code; no game code.

Proves (in CI, compile+link only — no iOS device/simulator run):
SDL3 3.4.22 static, MoltenVK 1.4.2 iOS `ios-arm64/libMoltenVK.a`,
Vulkan-Headers/volk 1.4.370.0 all build and link for `arm64-apple-ios`
with `VK_USE_PLATFORM_METAL_EXT`, and `vkCreateMetalSurfaceEXT` resolves.

On a real device the program additionally initialises SDL video, creates
an SDL Metal view, creates a Vulkan 1.1 instance through MoltenVK with
`VK_EXT_metal_surface`, enumerates the GPU and reports
`geometryShader` (expected **no** on Metal — see the rect-expansion
design in `patches/paintsplash/` and `docs/IOS_TARGET.md`).

Run via `.github/workflows/ios-sdl3-moltenvk-spike.yml` (macos-latest).
First-run risks: SDL3 iOS CMake under our minimal toolchain file
(find-root modes), MoltenVK tarball layout, missing framework deps at
link time. All are link/configure failures, fixable without redesign.
