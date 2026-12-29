# Paper Mario: Color Splash — Native iOS Port (Phase 2+3 groundwork)

A project to bring *Paper Mario: Color Splash* (Wii U) to iPhone/iPad as a
**native ARM64 iOS app** — the game's own PowerPC code statically recompiled
ahead of time and linked into an app you build and sign yourself on your own
Mac, from your own legally dumped copy of the game. Not an emulator, and not
a downloadable IPA: a built app contains recompiled Nintendo game code, so it
can never be distributed. You build it, you sign it, it stays on your devices.

> **Status: Phase 1b — finale flow + real iOS shell.** Nothing here plays
> the game yet. Phase 0 audited the upstream codebase (`docs/AUDIT.md`);
> Phase 1a added the no-Mac workflow (`docs/BUILD_WITHOUT_MAC.md`), the iOS
> target plan (`docs/IOS_TARGET.md`), and GitHub Actions workflows that
> compile-check the shell and build upstream's macOS target. Phase 1b
> documents the finale flow (below), upgrades the shell from placeholders
> to real import/validation/controller/lifecycle code, adds an iOS
> toolchain CI check, and adds `docs/GITHUB_SETUP.md` for getting this repo
> onto GitHub from a Chromebook. Still no game code anywhere in CI.
> The shell can also be baked into an **unsigned shell-only IPA** by CI
> (`.github/workflows/ios-shell-ipa.yml`, `tools/package-shell-ipa.sh`)
> for sideload-testing on a real iPhone — shell UI only, **no game
> files baked in**. That is not the finale IPA: the game enters only at
> Stage B below, on a Mac you control, from your own dump.

## Why this is plausible

No native iOS port of Color Splash exists (checked 2026-12-29). But most of
the hard work already exists in **[Paint Splash](https://github.com/SomeComputerGuy/paintsplash)**
(MPL-2.0): a native port of Color Splash for Android, Windows, Linux and
macOS (Apple silicon), built on ZeldaWWHDRecomp/Cemu lineage. It already:

- recompiles the game's PowerPC code to ARM64 with LLVM,
- renders GX2 graphics through Vulkan — and on macOS already runs on
  **MoltenVK** (Vulkan-over-Metal) with an SDL3 Metal surface,
- handles the GamePad second screen, touch input, controllers, saves and
  save states, and loads a decrypted `.wua` dump (USA/EU/JP).

The one thing it does that iOS forbids: it recompiles the game **on the
device at first launch** and links the result into executable memory with
LLVM ORC/JITLink. iOS's W^X rules make that impossible in a normally signed
app. So the iOS model is **build-on-Mac, precompiled**: the recompilation
happens on your Mac at build time (Paint Splash already ships a standalone
`recomp_llvm` tool that emits object files), the objects are linked into the
iOS app, and the app itself contains no LLVM, no JIT, and no code generation.
This is the same distribution model as BotWRecomp's iOS build and KartPad.

## The finale flow (your copy is added at the end)

Yes — the game itself only enters at the very end. Everything before that
is built and tested with **no game code at all**:

**Stage A — now (GitHub CI, no game code).** The iOS shell, the runtime
target, the MoltenVK fixes and the builder tooling are developed and
compile-checked on GitHub-hosted Mac runners. The repo is source-only and
safe to keep public (which also makes macOS CI free). Your dump, generated
game code and any built app **never touch GitHub** — `.gitignore` blocks
the obvious accidents, and the workflows contain no dump input by design.

**Stage B — the finale (a Mac you control: borrowed or rented).** Only
here does your own copy appear, and only on that Mac:

1. You bring your EUR v0 dump (`code/content/meta` folder from your own
   disc, dumped by you) to the Mac on your own storage.
2. The builder hash-verifies `code/main.rpx` (SHA-256 against the accepted
   EU v0 release) and refuses anything else. A downloaded copy is not an
   input this project supports.
3. The `recomp_llvm` host tool recompiles `main.rpx` into
   `arm64-apple-ios` Mach-O objects.
4. Those objects are statically linked with the iOS runtime + shell into
   an **unsigned IPA**. That IPA contains Nintendo game code: it is yours
   alone, never uploaded or shared. On a rented Mac, the dump, objects and
   IPA are deleted and the machine released/scrubbed afterwards
   (`docs/BUILD_WITHOUT_MAC.md`).

**Stage C — your iPhone + Windows PC.** The unsigned IPA is signed with
your own free Apple ID and sideloaded from Windows (iloader/SideStore;
7-day refresh). On first launch the app asks you to import the game
**assets** from your dump via the Files/document picker — assets are
copied into the app container on-device, never bundled into anything
shared. Saves/config live in the container with Files export.

So: development never waits on the dump, and the dump never leaves your
hands. See `tools/README.md` for the stage-by-stage builder outline.

## Plan

| Phase | Goal | State |
|---|---|---|
| 0 | Audit Paint Splash for iOS; scaffold this project | **This repo** |
| 1a | No-Mac development workflow: GitHub-hosted macOS CI for shell + upstream runtime, sideloading route, final-build options | **This repo** (`docs/BUILD_WITHOUT_MAC.md`) |
| 1b | Finale flow documented; shell upgraded to real import/validation/controller/lifecycle code; iOS toolchain CI check; GitHub setup guide; unsigned shell-only IPA from CI for sideload testing | **This repo** — the dump-touching half (standalone `recomp_llvm` on macOS emitting iOS objects, static-link table) still needs a Mac Tiago controls at finale time |
| 2 | Runtime on iOS: CMake iOS target for Paint Splash runtime (SDL3 + MoltenVK iOS build, FFmpeg or VideoToolbox for movies, container filesystem, lifecycle/backgrounding) | **Groundwork in repo (2026-12-29)**: SDL3+MoltenVK static-link spike (`spikes/sdl3-moltenvk/`), iOS runtime patches vs upstream `34b382e` (`patches/paintsplash/`, `git apply --check` verified), VideoToolbox decision stub, weak static recomp table. CI workflows authored; **not yet run** (workflow files need web-UI creation — connector cannot push them). Shell IPA already proven on Tiago's iPhone 13 (`.wua` import works). |
| 3 | Boot to title screen on device; fix MoltenVK gaps (geometry-shader rects first) | Groundwork only: rect gap logged + VS-expansion design at the feature gate (not implemented); boot-to-title still needs green runtime CI, shell↔runtime entry wiring, finale precompiled objects from Tiago's own dump on a Mac he controls |
| 4 | Playable slice: first level, touch + controller, GamePad screen layout, saves | Not started |
| 5 | Polish: performance/thermal profiles per device, save states, builder script + docs for other users | Not started |

## What we need from Tiago (checklist)

- [x] **Target device**: iPhone 13 (A15, 4 GB RAM, 128 GB storage),
      iOS 27.2.1 (build 24B156), confirmed 2026-12-29. Deployment target
      stays lower (iOS 17.0); 27.2.1 is the test OS.
      4 GB is below the earlier 6 GB working assumption: design for native
      30 fps, 720p or lower render scale, no frame interpolation, and the
      increased-memory-limit entitlement; expect jetsam/thermal limits to be
      a real constraint until measured on device.
- [x] **Your game disc**: European disc, owned by Tiago, to be dumped by him
      from his own Wii U. EU v0 is one of the three builds Paint Splash
      accepts exactly (USA v16, Japan v16, Europe v0; SHA-256 of
      `code/main.rpx` verified), so no update merge is needed. Still to do:
      the dump itself (decrypted folder with `code/content/meta`, or `.wua`);
      Tiago does not have Wii U access on 2026-12-29, maybe 2026-12-30.
      It must stay on Tiago's own storage — never uploaded to GitHub.
- [x] **Computers**: NO Mac. Windows PC with only 1 GB RAM, a Chromebook
      without Linux, the iPhone, and GitHub. Development therefore runs on
      GitHub-hosted macOS runners (`.github/workflows/ios-shell-check.yml`,
      `.github/workflows/upstream-macos-build.yml`); the Windows PC and
      Chromebook handle SD-card formatting/copying, GitHub web, and (Windows)
      sideloading tools. See `docs/BUILD_WITHOUT_MAC.md`. The final
      precompiled build still needs a Mac Tiago controls (borrowed or rented
      cloud Mac) because the dump and generated game code must never be
      uploaded to GitHub.
- [ ] **Apple developer account type**: free (7-day signing, 3-app limit) or
      paid (1-year signing, extended-virtual-addressing entitlement).
      Assumed free until confirmed; design must fit without paid-only
      entitlements.
- [x] **Controller**: Bluetooth controller available. Color Splash is still
      heavily GamePad-touch-driven (painting, cards, cutouts), so the touch
      layout matters either way; the controller covers sticks/buttons.
- [x] **Priorities (set by the iPhone 13's 4 GB RAM)**: one-screen layout on
      iPhone, native 30 fps, render scale ≤720p, no frame interpolation,
      plain saves first (save states gated by measured memory headroom).

## Legal boundaries

- Bring your own legally dumped game. This project contains **no** Nintendo
  code, assets, keys, or firmware, and never will.
- Never distribute a built app/IPA or generated game code — it contains
  Nintendo's code. Publish source and builder only; each user builds on
  their own Mac from their own dump.
- Upstream Paint Splash is MPL-2.0; modifications to its files stay MPL-2.0
  and must be published as source. Original code/docs in this scaffold are
  also MPL-2.0 for simplicity. See `NOTICE.md`.
- SplashComp/NativeU macOS Metal work was noted during research but its
  licensing is unclear; we do not copy from it. Paint Splash via MoltenVK is
  the licence-clean base.

## Layout

```
docs/AUDIT.md            Phase 0 audit: upstream anatomy, iOS blockers, verdict
docs/BUILD_WITHOUT_MAC.md  No-Mac workflow: GitHub CI, sideloading, final build
docs/IOS_TARGET.md       iOS CMake target plan: deps, geometry-shader fix, entitlements
docs/GITHUB_SETUP.md     Chromebook step-by-step: create repo, upload, run workflows
cmake/ios.toolchain.cmake  iOS CMake toolchain (CI-checked via cmake/toolchain-test)
.github/workflows/       CI: shell typecheck, toolchain check, upstream macOS build,
                         unsigned shell-only IPA (no game code)
ios-shell/               SwiftUI + Metal shell: dump import/validation, controller,
                         touch GamePad model, lifecycle/memory handling
tools/                   Finale builder outline, stage A/B/C (not yet functional);
                         package-shell-ipa.sh builds the unsigned shell IPA
spikes/sdl3-moltenvk/    Phase 2 spike: SDL3+MoltenVK static-link smoke test (iOS)
patches/paintsplash/     Phase 2/3 patches vs upstream 34b382e (MPL-2.0):
                         PAINTSPLASH_IOS static runtime, no LLVM/JIT/updater/FFmpeg
NOTICE.md                Attribution and licensing notes
```
