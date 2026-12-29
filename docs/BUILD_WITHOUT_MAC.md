# Building without owning a Mac

Date: 2026-12-29. Tiago's confirmed setup: iPhone 13 (A15, 4 GB RAM,
128 GB storage) on iOS 27.2.1 (build 24B156), European Color Splash disc he
owns (Wii U access maybe 2026-12-30), Bluetooth controller, **no Mac**, a
Windows PC with 1 GB RAM, a Chromebook without Linux, and GitHub.

The one hard rule that shapes everything below: **the game dump and any
generated/recompiled game code never go to GitHub** (or any other cloud
service). A built app contains Nintendo's recompiled code and must never be
distributed. Everything that touches the dump happens on a machine Tiago
controls; everything else can happen in CI.

## The split: what runs where

| Work | Where | Why |
|---|---|---|
| Compile-check iOS shell + runtime code | GitHub-hosted macOS runners | No game code involved |
| Build upstream Paint Splash macOS target | GitHub-hosted macOS runners | Upstream already does this in its own CI; proves runtime/SDL3/MoltenVK/LLVM compile on Apple silicon |
| iOS runtime development (platform layer, geometry-shader fix) | GitHub CI + code review in browser | Compile-only feedback; no device testing |
| Dump the EUR disc | Tiago's Wii U + SD/USB storage | His disc, his console |
| Copy/verify dump files, format SD card | Windows PC / Chromebook | Plain file operations |
| Recompile game code (`recomp_llvm` on `main.rpx`) | A Mac Tiago controls (borrowed/rented) | Input is Nintendo code; output is Nintendo code |
| Link + package unsigned IPA | Same Mac | Contains recompiled game code |
| Sign + install on iPhone | Windows PC (iloader/Sideloadly) or on-device (SideStore) | Free Apple ID signing |
| Playtest / performance tuning | iPhone 13 | The only real device available |

## GitHub-hosted macOS runners (the development Mac)

Two workflows in this repo:

- `.github/workflows/ios-shell-check.yml` — typechecks the Swift shell
  against the iOS SDK on `macos-latest`. Fast (minutes).
- `.github/workflows/upstream-macos-build.yml` — checks out upstream Paint
  Splash at a pinned commit and builds its macOS `paintsplash` target
  (runtime + SDL3 + MoltenVK + embedded LLVM recompiler) with no game dump.
  This is the same build upstream's own `macos.yml` workflow runs on
  GitHub-hosted runners (theirs pins `macos-26`, 180-minute timeout, LLVM
  build cached), so feasibility is already demonstrated upstream; our
  workflow is a leaner version (no packaging, no release upload) that also
  serves as the template for the future iOS-target CI job.

Cost: standard GitHub-hosted runners are free and unlimited on **public**
repositories; private repositories draw from a monthly dollar pool
($12/month on GitHub Free, with macOS billed at $0.062/minute — roughly
190 macOS minutes). Sources:
<https://www.codetalenthub.io/github-actions-free-tier/>,
<https://latchkey.dev/learn/cost/github-actions-pricing-explained>.
Recommendation: keep this repo **public** (it is source-only, MPL-2.0, and
contains no game code — that is exactly what makes public safe) so macOS CI
is free. The LLVM-from-source step is the long pole; the workflow caches
`build/llvm-macos/install` keyed on upstream's build script, so only the
first run (and upstream LLVM bumps) pay it.

What CI cannot do: run the game (no dump, by design), test on a real
iPhone, sign with Tiago's Apple ID, or measure memory/thermals on the
4 GB iPhone 13. Compile-green is necessary, not sufficient.

## The 1 GB Windows PC: what it can and can't do

Can:

- Format the SD card/USB drive FAT32 (32 KB clusters) for Dumpling, and copy
  the dumped `code/content/meta` folders off it. File copying is fine at
  1 GB RAM; just don't run a browser with 40 tabs alongside.
- Run **iloader** or **Sideloadly** to sign/install IPAs over USB (see
  sideloading below). Both are small native tools; iTunes (Apple's desktop
  version, not Microsoft Store) must be installed first for the device
  driver. Sideloadly 0.80.0 was rewritten in Rust specifically to use less
  memory (<https://libshortcut.com/blog/install-ipa-with-sideloadly/>).
- GitHub in a browser: edit files, read CI logs, trigger workflows.

Can't (realistically):

- Compile anything meaningful: no Xcode (macOS-only), and 1 GB RAM rules
  out building LLVM/SDL3/the runtime locally even for Windows. Paint
  Splash's own Windows build is also out of reach locally — irrelevant,
  CI covers compilation.
- Run Cemu to convert the dump to `.wua` comfortably. Not needed: the
  decrypted folder format is accepted, and `.wua` conversion can happen
  later on the borrowed/rented Mac if wanted.

## The Chromebook (no Linux)

Can: GitHub web UI (editing, CI logs, workflow dispatch), reading docs,
downloading release files to move via SD/USB, formatting removable storage
(FAT32) in the Files app.

Can't: run iloader/Sideloadly (needs Linux, which is off), compile code,
or sideload. Treat it as a browser terminal for GitHub. If Linux were ever
enabled, iloader has a Linux build — but the plan does not depend on it.

## Sideloading/signing the eventual unsigned IPA from Windows

The final build produces an **unsigned** IPA on the borrowed/rented Mac.
Signing happens with Tiago's own free Apple ID. Free-account limits that
apply to every tool: apps expire after **7 days** and need re-signing, max
**3 sideloaded apps** installed at once (SideStore itself counts as one),
max **10 App IDs per 7 days**
(<https://tweakios.com/guides/how-to-sideload-apps-on-iphone>,
<https://builds.io/blog/technologies/ios-technologies/iloader-sidestore-install-guide/>).
A paid developer account ($99/year) removes the 3-app limit and extends
signing to a year, and is the only route to the
extended-virtual-addressing entitlement; the design must fit without it.

Route A — **iloader from Windows (recommended first install)**:
install iTunes (apple.com version), connect iPhone by USB, Trust, sign in
to iloader with the Apple ID, then either Install SideStore or Import IPA
directly. iloader also places the pairing file SideStore needs. Then on
the iPhone: trust the developer profile (Settings > General > VPN & Device
Management) and turn on **Developer Mode** (Settings > Privacy & Security,
restart required). iloader 2.4.8 is currently the tool that signs in
reliably (see caveat below)
(<https://libshortcut.com/blog/install-ipa-with-sidestore/>).

Route B — **SideStore on-device refresh**: once installed via iloader,
SideStore re-signs apps on the phone before the 7-day expiry, using a
local VPN tunnel (WireGuard app now; LocalDevVPN was removed from the App
Store in December 2026) plus the pairing file
(<https://tweakios.com/guides/how-to-sideload-apps-on-iphone>).
On Tiago's iOS 27.2.1 specifically: SideStore reportedly runs on iOS 27,
but on 27.2 a Shortcuts automation that refreshes apps can fail if the
phone hasn't been unlocked recently — refresh manually in SideStore
instead of trusting an unattended Shortcut
(<https://libshortcut.com/blog/install-ipa-with-sidestore/>).

Route C — **Sideloadly from Windows**: sign+install the IPA over USB/Wi-Fi;
auto-refresh only works while the PC is on and Sideloadly running. Needs
desktop iTunes + iCloud from apple.com, not Microsoft Store versions
(<https://libshortcut.com/blog/install-ipa-with-sideloadly/>).

### Caveat: late-December 2026 sign-in breakage — re-check before use

As of 2026-12-28/29, Apple-side sign-in changes (from 2026-12-25) are
breaking free-signing tools: SideStore sign-in fails with errors `-20970`
and `-29004` even with correct passwords, and there is **no official
SideStore build with a fix yet**; iloader 2.4.8 does contain a fix and can
sign in and install, but SideStore's own in-app sign-in may still fail
afterwards, so the current practical route is iloader's Import IPA and
re-signing from Windows every 7 days until SideStore ships the fix.
Sideloadly's changelog did not mention these codes as of 2026-12-28.
Sources: <https://github.com/LiveContainer/LiveContainer/issues/1824>,
<https://libshortcut.com/blog/install-ipa-with-sidestore/>,
<https://libshortcut.com/blog/install-ipa-with-sideloadly/>,
<https://tweakios.com/guides/sidestore-errors>.
**Re-check tool status on the day of first install**; this is moving
weekly. Also: stop after 2–3 failed sign-in attempts — repeated failures
can lock the Apple ID. Consider a secondary Apple ID for signing.

Entitlement note: the increased-memory-limit entitlement (important on the
4 GB iPhone 13) must survive re-signing — it has to be in the IPA's
entitlements *and* enabled on the App ID, and some sideloaders strip it by
default (SideStore with a free ID reportedly does; AltStore/Impactor/Xcode
personal team keep it). Verify on device via `os_proc_available_memory`
headroom after install; see `docs/IOS_TARGET.md`. Source:
<https://www.armgit.com/armgit/NX2Apple/blob/main/ENTITLEMENTS.md>.

## The final precompiled build: borrowed vs rented Mac

One step cannot move to CI or Windows: running `recomp_llvm` over Tiago's
`main.rpx` and linking the result into the app. Options, in order of
preference:

1. **Borrowed Apple-silicon Mac** (friend/family/library/school): free,
   dump never leaves a machine in the room, delete the working folder
   afterwards. Needs: Xcode (or at least command-line tools + iOS SDK),
   Homebrew LLVM 23/clang 23, CMake, Ninja, glslc — the same dependency
   set as upstream's macOS build. Budget an afternoon for first build
   (LLVM build dominates; cache it on an external drive if repeat visits
   are possible).
2. **Rented cloud Mac**: dedicated Mac mini M4 rentals run roughly
   $14–21/day from boutique providers, ~$149/month at MacStadium, or AWS
   EC2 Mac at $1.23/hour with a 24-hour minimum (~$29.52/day) and Scaleway
   at €0.22/hour (24-hour minimum) in Europe; Apple's licensing imposes
   the 24-hour minimum lease everywhere. Prices checked Dec 2026:
   <https://macstripe.com/en/blog/articles/2026-cloud-mac-comparison-price-spec-performance-experience/2026-cloud-mac-comparison-price-spec-performance-experience.html>,
   <https://myremotemac.com/best-mac-cloud-hosting>.
   Dump-handling precautions if renting: upload the dump over SSH/SCP
   only (never a public link), work in a fresh user account, and when
   done delete the dump, generated objects, build tree and IPA from the
   rental, empty trash, and terminate/release the machine so the provider
   scrubs it. Prefer providers advertising dedicated (not shared) hardware
   and disk wiping on release. Accept that this is a trust decision —
   borrowed hardware avoids it entirely.
3. **Buy a used Apple-silicon Mac mini later** if the project becomes a
   habit; not required to start.

Whichever route: the unsigned IPA comes back to Tiago (USB drive / his own
storage), gets signed from his Windows PC, and is never uploaded anywhere.

## Order of operations from here

1. Tiago dumps his EUR disc (Dumpling) and keeps the decrypted folder safe.
2. CI proves upstream macOS build + iOS shell compile (this phase).
3. iOS runtime target developed against CI compile checks
   (`docs/IOS_TARGET.md`).
4. Borrowed/rented Mac session: baseline upstream macOS run with his dump,
   then `recomp_llvm` iOS-object spike, then full unsigned IPA.
5. Sign/install from Windows via iloader; playtest on iPhone 13; iterate
   (each iteration that touches game code needs another Mac session —
   batch changes accordingly).
