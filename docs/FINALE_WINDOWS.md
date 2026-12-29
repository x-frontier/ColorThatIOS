# Finale without a Mac: Windows recomp tool + local link, ESign signing

Date: 2026-12-29. Constraints (confirmed by the builder): native AOT
recompilation only (no emulator, no JIT), ESign with a standard
distribution certificate is kept, no Mac, GitHub Actions available,
Europe `.wua` dump, Windows PC with 1 GB RAM, iPhone 13 (A15, 4 GB).

Hard rule (unchanged from `docs/BUILD_WITHOUT_MAC.md`): **the dump and
any recompiled game code never go to GitHub or any cloud service.**
Actions builds tools and game-free archives; everything that touches the
dump runs on the builder's own PC; the final IPA is signed in ESign on
the phone and never distributed.

## Split of work

| Piece | Where | Game code? |
|---|---|---|
| `recomp_llvm` host tool (Windows/Linux build, iOS target) | Actions builds, builder runs locally | Tool: no. Running it: yes, local only |
| `ops.bc` (ops.c bitcode, arm64-apple-ios17.0) | Actions | No |
| Hooks dir, EUR release map | Repo/Actions | No |
| `.wua` → `main.rpx` extractor | Actions builds, builder runs locally | Running it: yes, local only |
| Game objects `m_<hash>.o` | Builder's PC | Yes — never uploaded |
| Registration unit (generated table) | Generated locally | Yes — never uploaded |
| Shell+runtime+SDL3+MoltenVK partial link (`ld -r`) | Actions (macOS runner, real SDK) | No |
| Final link (`ld64.lld`) + bundle assembly | Builder's PC | Yes — local only |
| Sign + install | ESign on iPhone | — |

## What the patch already provides (2026-12-29)

In `patches/paintsplash/0001-ios-runtime-target.patch`:

1. `cmake/recomp_inputs.cmake`: new `PAINTSPLASH_RECOMP_TARGET=ios`
   branch — AArch64 LLVM components, `PAINTSPLASH_TARGET_IOS="17.0"`
   define, ops flags `--target=arm64-apple-ios17.0`. `ops.c` includes
   only `ppc.h`, so no iPhoneOS sysroot is passed; re-verify if `ops.c`
   gains SDK includes.
2. `runtime/src/recomp/target.h`: iOS triple is now checked **before**
   `_WIN32`, so a Windows-hosted tool with the iOS define emits
   `arm64-apple-ios17.0` Mach-O objects instead of
   `aarch64-w64-windows-gnu` objects.
3. `runtime/tools/recomp_llvm.cpp`: optional `[opt-level]` argument
   (0–3, validated), forwarded to `CompileOptions::optLevel`. Use `2`
   on the 1 GB PC; default remains O3.
4. `CMakeLists.txt`: cache-string documents the `ios` target value.

Not yet proven: CI compile of the tool with `PAINTSPLASH_RECOMP_TARGET=ios`
(Linux branch), and that emitted objects link against the iOS runtime.

## Still to build

### 1. Windows port of `recomp_llvm` — groundwork in patch (2026-12-29)

Implemented in the patch, not yet CI-proven:

- `cmake/host_tools.cmake` + options `PAINTSPLASH_WUA_EXTRACT` /
  `PAINTSPLASH_RECOMP_TOOL`: branch before the desktop app, so a
  Windows configure builds tools only. Windows uses the existing
  mingw setup (`cmake/windows.cmake`: `windows_program()`, posix.h
  shim, zlib_static) and links `platform_windows.cpp` + `crash_info.cpp`
  for `platform::start_child`/shared-memory/child-memory.
- `<dirent.h>` replaced with `std::filesystem::directory_iterator` in
  `runtime/tools/recomp_llvm.cpp` (hooks listing) and
  `runtime/src/recomp/compile.cpp` (`find_object`,
  `remove_partial_files`). `<sys/wait.h>`/`<unistd.h>` stay: the
  Windows build is mingw-w64, which provides waitpid/kill/usleep
  declarations; `platform_windows.cpp` implements the missing pieces.
- Worker protocol verified from source (`build_code.cpp`:
  `opt.worker = {"--prepare-part", packs_dir, gameDir, outDir}`;
  `compile.cpp` appends `{memory, index}`; desktop `main` dispatches
  `argc == 7`). The tool now sets
  `opt.worker = {"--prepare-part", RPX, OPS_BC, HOOKS_DIR, OUTDIR,
  WORK, JOBS, OPT}` on `_WIN32` and dispatches that form (10 args after
  the program name, memory+index last) to
  `recomp::compile_part(opt, index, memory)`, reconstructing hooks
  text exactly as the parent does.
- Release-map `.incbin` in `host_tools.cmake` uses the existing
  `RODATA_SECTION`/`SYMBOL_PREFIX` variables (`.rdata,"dr"` on
  Windows, `.rodata` on Linux, `__TEXT,__const` + `_` on Apple).
- `EmitDwarfUnwind`: `codegen.cpp` sets it `Always` only for macOS.
  Whether iOS objects need it for backtraces/EH is unverified — decide
  by spike (link + crash-backtrace test), not by guessing.
- Unverified: Windows LLVM 23.1.8 install layout
  (`build/llvm-windows/install`, as desktop), mingw compile of the
  tool, worker spawn on a real Windows PC, RAM/time (below).

RAM/time on the 1 GB PC is the main risk: per-worker estimate is
160 MB + 8 bytes/work-unit (`runtime/src/recomp/jobs.h`); default module
size 16,000 work (`compile.h:kModuleSize`) ≈ 288 MB/worker. Run
`jobs=1`, smaller work-per-module (e.g. 4000), opt-level 2. Peak RSS
and wall time are unknown until measured on that PC. If it OOMs at
every module size, fallbacks are AOT-compile on the iPhone and export
objects (larger engineering: LLVM-for-iOS + fork→threads) or a
borrowed/rented Mac (`docs/BUILD_WITHOUT_MAC.md`).

### 2. `.wua` → `main.rpx` extractor — implemented in patch (2026-12-29)

`runtime/tools/wua_extract.cpp` (option `PAINTSPLASH_WUA_EXTRACT`, no
LLVM; links `disc/wua.cpp` + `sha256.cpp` + `zstd_dec`, plus
`platform_windows.cpp`/`crash_info.cpp` on Windows for
pread/fsync/mkdir/sync):

```
wua_extract [--list] [--rpx-only] ARCHIVE.wua OUTDIR
```

In-archive path `code/main.rpx` is verified from `wua.cpp` itself
(title directory stripped in `Archive::open`, `code/*.rpx` ranking
prefers `code/main.rpx`). Default is full extraction with SHA-256
verification (`Archive::extract`); `--rpx-only` uses `extract_some`
(capped at 128 MiB total inside `disc::Archive` — if `main.rpx`
exceeds that it fails and full extraction is the fallback; actual
RPX size unverified). Title ID is printed; EUR v0 identity is still
enforced downstream by `recomp_llvm`'s release check
(`gameid::select`). Not yet CI-proven on Windows/Linux.

In-app extraction is separate and now wired (2026-12-29): the shell
stages `Game/game.wua`; on launch with no extracted tree it calls
`ps_ios_extract_wua` (bridge, `disc::Archive::extract` with checkpoint
resume + SHA-256 verify + free-space pre-check), which produces
`Game/code/main.rpx` + `content/` + `meta/` for `ps_ios_start`.
Shell-only builds resolve the symbol via dlsym and report unavailable.
The `.wua` is kept after extraction (disk cost: archive + tree).
This does not replace the host extractor above: the finale still needs
`main.rpx` on the PC for recompilation.

### 3. Registration-unit generator — implemented in patch (2026-12-29)

`recomp_llvm` now accepts `--emit-table=PATH` (anywhere in argv;
positional arguments unchanged). After a successful compile it reloads
the RPX with the same `Program` analysis, `gameid::select` release
check, USA-address function naming (`f_%08X` / `f_E%08X`, emit.cpp
`sym()`) and import naming (`imp_<lib>_<name>`, emit.cpp
`import_symbol()`) as `loader.cpp`, and writes a C++ registration unit
defining the strong symbols that
`runtime/src/ios/static_recomp_table.cpp` currently provides weakly.
Table semantics mirror `loader.cpp` `load_game_code()`: functions in
`prog.entries` order (sorted; generator refuses unsorted entries),
imports in slot order with `addr = slot` for functions / `dataAddr`
for data. Unimplemented function imports get a **weak stub** in the
generated unit calling `hle_unimplemented(c, lib, name)` (loader.cpp's
stub pool), so a strong HLE definition in the runtime wins and a
missing one links and logs instead of failing the finale link.
Generated tables/globals are `__attribute__((used))`; compile the unit
with `-I runtime/include`. Not yet proven: CI compile of the tool and
a finale link against real objects (no dump in CI, ever).

Original design notes:

```c
const RecompEntry* g_recomp_funcs;        // {uint32_t addr; PpcFunc fn}
unsigned g_recomp_func_count;
const RecompImport* g_recomp_imports;     // {slot, addr, lib, name, is_func, fn}
unsigned g_recomp_import_count;
uint32_t g_recomp_entry_point;
```

(`runtime/include/recomp_table.h`.) On desktop/Android,
`runtime/src/recomp/loader.cpp` fills these after JITLink lookup of
`f_<addr>` game functions and `imp_<lib>_<name>` imports; the generator
must produce the same tables statically:

- Inputs (all local): the RPX analysis the tool already does (function
  list, imports, entry point) — ideally `recomp_llvm` itself gains a
  `--emit-table` mode reusing its `Program`/plan data instead of a
  separate parser re-deriving it. That is the design preference; a
  standalone generator parsing object symbol tables is the fallback and
  must be checked against loader semantics (which functions are
  included, import slot assignment, weak/strong import stubs).
- Output: one `.cpp`/`.c` file with `extern "C"` declarations of every
  `f_XXXXXXXX` / `imp_...` symbol and the five table definitions,
  sorted by guest address if the runtime expects sorted lookup (verify
  in loader/runtime lookup code before generating).
- The generated file contains game addresses/import names: generated
  and kept locally, never committed or uploaded.
- Dead-strip control: table must reference every function so the
  linker keeps them; mark table symbols used/exported as needed and
  verify with a link map that no `f_*` was stripped.

### 4. Final link without an Apple SDK — tooling implemented (2026-12-29)

`tools/finale-link/` (see its README; not yet spike-proven):

- `generate_stubs.py`: reads `nm` output (undefined symbols of our
  own partial/game/registration objects) and emits a stub sysroot of
  minimal tapi-v4 `.tbd` files grouped by known install name
  (libSystem, libc++, libc++abi, libobjc, Swift runtime libs,
  frameworks from `cmake/ios.cmake` + `tools/package-shell-ipa.sh`).
  ObjC class/ivar symbols route by class-name prefix, Swift symbols
  by mangled module, C symbols by prefix/exact tables; weak symbols
  go to `weak-symbols`. Unclassified symbols are reported in
  `unknown-symbols.txt` (fail with `--strict`) for `--map` pinning —
  never guessed, since a wrong grouping links but records the wrong
  library and fails at launch. Our own undefined symbols
  (`ps_ios_*`, `f_*`, `imp_*`, `g_recomp_*`) are reported separately
  and never stubbed. Synthetic tests:
  `tools/finale-link/tests/test_generate_stubs.py` (passing).
- `link-finale.sh` / `link-finale.bat`: `ld64.lld` (19+; older
  miswires ObjC selector stubs) final link
  (`-arch arm64 -platform_version ios 17.0 17.0 -e _main -dead_strip
  -export_dynamic -ObjC`), force-keeping every `ps_ios_*` bridge
  symbol (dlsym-resolved in `RuntimeBridge.swift`) and the
  `g_recomp_*` table globals via `-u`, verified in the link map;
  then bundle assembly (`Info.plist`, `PkgInfo`,
  `Payload/<App>.app` zip, unsigned, no embedded
  signature/entitlements) and printed manual ESign steps. Game
  objects/registration unit are optional inputs so spike 2 can run
  shell-only. No embedded frameworks (static SDL3/MoltenVK) — good
  for ESign.
- Actions (macOS runner, legitimate SDK) still owes the partial link:
  shell + `paintsplash_runtime` + SDL3 + MoltenVK + glslang +
  libarchive into one relocatable object (`ld -r`) plus its `nm -u`
  undefined-symbol dump and a link manifest (frameworks, deployment
  target 17.0, entitlements file). Swift compilation stays in
  Actions.
- SDK problem unchanged: `.tbd` stubs normally come from Xcode's
  iPhoneOS SDK; Apple's license forbids using/redistributing the SDK
  on non-Apple hardware, so **do not bundle SDK stubs in the repo or
  artifacts, and do not download SDK mirrors**. The generator above
  copies no SDK content (symbols from our objects, install names are
  well-known system paths), but generated-stub legal status and
  completeness (ObjC class/category symbols, Swift stdlib set,
  weak/re-export symbols, version stamps) remain **unverified** —
  spike 2 gates the route.
- ESign/standard cert: fine for AOT. Caveats: bundle ID must match an
  explicit-App-ID provisioning profile if that is what the cert uses
  (shell placeholder is `dev.colorsplash.shell`); and
  `increased-memory-limit` survives signing only if the profile
  authorizes it — verify the actual profile entitlements and measure
  `os_proc_available_memory` headroom on device. "Standard cert" alone
  does not tell us explicit vs wildcard profile.

## Spike order

1. Actions builds Linux `recomp_llvm` with
   `PAINTSPLASH_RECOMP_TARGET=ios` (compile-check, no dump); then
   Windows port; builder runs `jobs=1`, small modules, opt-level 2 on
   the 1 GB PC and measures RAM/time.
2. Actions partial-link + `nm -u` dump; locally
   `tools/finale-link/generate_stubs.py --strict` then
   `link-finale.bat` links the shell (weak empty table); ESign
   installs; shell boots. Proves link/sign before game objects exist.
3. Extractor + registration generator + full local link.
4. Profile entitlements / memory headroom verification on device.

If spike 1 OOMs at every module size → iPhone-AOT-export or Mac
fallback. If spike 2 fails → Mac route only
(`docs/BUILD_WITHOUT_MAC.md`).

## Unknowns (flagged, not guessed)

- LLVM peak RSS / wall time on the specific 1 GB PC; its CPU.
- `ppc.h` SDK-independence for ops bitcode (currently believed, verify).
- iOS unwind (`EmitDwarfUnwind`) requirement.
- Generated-`.tbd` legality and completeness (Swift/ObjC symbols).
- Builder's ESign profile type; `increased-memory-limit` authorization.
- Exact `.wua` in-archive path for `main.rpx`; worker self-invocation
  argument format; table sort-order expectation; import stub semantics.
- Shell↔runtime entry wiring (Phase 3) — needed by every route.
