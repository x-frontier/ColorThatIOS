# Finale builder outline (not yet functional)

The game copy is added **only at the finale**, on a Mac the builder
controls. Everything before that is developed and tested with no game
code. See `../README.md` ("The finale flow") and `../docs/AUDIT.md` §3
for why on-device recompilation is impossible on iOS and this model is
required.

## Stage A — now: GitHub CI, no game code

- Develop the iOS shell (`../ios-shell/`), the runtime iOS target
  (`../docs/IOS_TARGET.md`) and this builder tooling as source only.
- CI on GitHub-hosted macOS runners compile-checks the shell, proves the
  iOS CMake toolchain, and builds upstream Paint Splash's macOS target.
- **Never on GitHub:** the dump, `code/main.rpx`, generated objects/code,
  keys, or any built app/IPA. The repo stays public-safe source; the
  workflows have no dump input by design and `.gitignore` blocks the
  obvious file types.

## Stage B — the finale: borrowed/rented Mac, your dump, unsigned IPA

Run locally on a Mac you control (borrowed preferred; rented cloud Mac
with the scrub precautions in `../docs/BUILD_WITHOUT_MAC.md`):

1. **Prerequisites (Mac):** Xcode + iOS platform, Homebrew `llvm@23`
   (clang/LLVM 23.1.8), CMake, Ninja, `glslc`. Your own decrypted dump —
   for Tiago: the EUR v0 `code/content/meta` folder dumped from his own
   disc. (Accepted builds overall: USA v16 / JP v16 / EU v0.)
2. **Verify dump:** title ID, region, version from `meta/meta.xml`, then
   SHA-256 of `code/main.rpx` against the accepted release. Refuse
   anything else. A downloaded copy is not a supported input.
3. **Recompile game code (host tool):** build Paint Splash's
   `recomp_llvm` as a macOS host tool and run it against `main.rpx` with
   an `arm64-apple-ios<target>` triple and iOS-sysroot `ops.c` bitcode,
   producing Mach-O object files. *(Remaining Phase 1b/2 work: today the
   tool only builds on Linux and targets Android/Linux/macOS triples.)*
4. **Build runtime for iOS:** CMake iOS target for the Paint Splash
   runtime (SDL3 iOS + MoltenVK iOS + glslang/VMA/volk; VideoToolbox for
   movies; updater and Android/desktop-only code excluded).
   *(Phase 2 work.)*
5. **Static link:** runtime + generated objects + generated
   function/import table registration + Swift shell into an app bundle,
   packaged as an **unsigned IPA**. No LLVM, no JIT in the app.
6. **Clean up (rented Mac):** copy the IPA to your own storage, delete
   the dump, generated objects and build tree, empty trash, release the
   machine so the provider scrubs it.

## Stage C — iPhone + Windows: sign, sideload, import assets

1. **Sign/sideload from Windows:** iloader (currently the working signer)
   or SideStore with your own free Apple ID — 7-day signing, 3-app limit,
   Developer Mode on. See `../docs/BUILD_WITHOUT_MAC.md` for the current
   tool caveats (late-Dec-2026 sign-in breakage, WireGuard VPN).
2. **First run on device:** the shell's document picker imports your
   dump's assets (`code/content/meta` folder or `.wua`) from Files into
   the app container, validates layout + `meta/meta.xml` (EU v0 expected,
   warns on mismatch), and bookmarks the source. Assets are never bundled
   into anything shared.
3. **Play:** saves/config in the container, Files-app export for backups,
   Bluetooth controller + touch GamePad overlay.

## Hard rules

- The built app contains recompiled Nintendo game code: **never
  distribute it**, never upload it, never commit generated objects/code.
- No game files, keys, or firmware are downloaded by any step. The dump
  is the builder's own, supplied locally at Stage B/C only.
- Generated artifacts live outside the repo (gitignored `finale/` build
  directory on the Mac).
