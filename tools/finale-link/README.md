# Finale link tooling (no Mac, ESign signing)

Implements spike 2/3 of `docs/FINALE_WINDOWS.md`: final-link the
Actions-built partial object (+ locally recompiled game objects at the
real finale) with `ld64.lld` against generated `.tbd` stubs, assemble
an unsigned IPA, sign manually in ESign on the phone.

Hard rules: no Apple SDK content is copied or downloaded; game
objects, the registration unit and the final IPA never leave the
builder's PC/phone and are never distributed.

## 1. Generate stubs from undefined symbols

On the machine that has the partial object (or from an `nm` dump
produced in Actions alongside it — symbol names of our own objects
only, no game code):

```sh
llvm-nm -u partial.o > undefined.txt
# At the real finale, append game/registration undefined symbols:
llvm-nm -u game-objects/*.o registration.o >> undefined.txt

python3 tools/finale-link/generate_stubs.py undefined.txt \
    --out stubs --strict
```

- Symbols are grouped by known install name (libSystem, libc++,
  libc++abi, libobjc, Swift runtime libs, and the frameworks in
  `cmake/ios.cmake` + `tools/package-shell-ipa.sh`) into a stub
  sysroot tree of tapi-v4 `.tbd` files, plus `manifest.json`.
- Unclassified symbols land in `stubs/unknown-symbols.txt` and fail
  `--strict`. Pin them with `--map overrides.json`
  (`{"_symbol": "/install/name"}`) after verifying where they really
  live — never guess: a wrong grouping links but records the wrong
  library in the binary and fails at launch.
- Our own undefined symbols (`ps_ios_*`, `f_*`, `imp_*`, `g_recomp_*`)
  are reported in `stubs/our-undefined-symbols.txt` and never stubbed;
  they must be satisfied by the partial/game/registration objects.

## 2. Link + bundle

Windows (the builder's PC):

```bat
set PARTIAL_O=partial.o
set STUBS_DIR=stubs
set INFO_PLIST=ios-shell\Resources\Info.plist
rem Real finale only:
set GAME_OBJ_DIR=game-objects
set REGISTRATION_O=registration.o
tools\finale-link\link-finale.bat
```

POSIX equivalent: `tools/finale-link/link-finale.sh` with the same
environment variables.

Both scripts: require `ld64.lld` 19+ (older miswires ObjC selector
stubs; the `.sh` enforces it, the `.bat` prints the version to check),
link `-arch arm64 -platform_version ios 17.0 17.0 -e _main
-dead_strip -export_dynamic -ObjC`, force-keep every `ps_ios_*`
bridge symbol (resolved via `dlsym` in `RuntimeBridge.swift`) and the
`g_recomp_*` table globals with `-u`, verify them in the link map,
then assemble `Payload/<App>.app` (`Info.plist` + `PkgInfo`, no
signature/entitlements embedded) and zip the unsigned IPA.

## 3. Sign in ESign (manual, on the iPhone)

1. Copy the IPA to the phone by local transfer only.
2. ESign → import IPA → sign with the standard certificate. Bundle
   ID must match the provisioning profile if it is explicit-App-ID
   (shell placeholder: `dev.colorsplash.shell`);
   `increased-memory-limit` survives only if the profile authorizes
   it.
3. Install, launch, import the Europe `.wua` in-app for assets.

## Tests

Both link scripts first run `check_info_plist.py`: the plist is
copied verbatim into the `.app`, so `CFBundleExecutable` must match
`APP_NAME` and `MinimumOSVersion` must match `DEPLOYMENT_TARGET`, or
the ESign-signed app will not launch.

```sh
python3 tools/finale-link/tests/test_generate_stubs.py
python3 tools/finale-link/tests/test_check_info_plist.py
python3 tools/finale-link/tests/test_bridge_consistency.py
python3 tools/finale-link/tests/test_framework_consistency.py
python3 tools/finale-link/tests/test_finale_script_parity.py
```

Synthetic `nm` output only; no SDK, dump, or game code involved.

```sh
CLANG=clang LLVM_NM=llvm-nm LD64_LLD=ld64.lld \
  bash tools/finale-link/tests/spike_synthetic_link.sh
```

Proven 2026-12-29 on Linux (LLVM 23.1.8): a freestanding
`arm64-apple-ios17.0` object exporting the `ps_ios_*` bridge and
`g_recomp_*` globals, stubbed from its own undefined symbols and
final-linked by `link-finale.sh`, produces an unsigned IPA whose
binary is Mach-O 64-bit arm64 (`NOUNDEFS|DYLDLINK|TWOLEVEL|PIE`)
with all bridge/table symbols present. Still unproven against a real
Actions partial link (see `docs/FINALE_WINDOWS.md` unknowns:
generated-stub legality/completeness, Swift/ObjC symbol coverage).
