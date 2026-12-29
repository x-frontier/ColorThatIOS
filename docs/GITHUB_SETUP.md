# GitHub setup from a Chromebook (no Linux needed)

Goal: get this source-only project into a **public** GitHub repo and run
its workflows, using only the Chromebook's browser and Files app.

Why public? GitHub-hosted macOS runners are free/unlimited for public
repos; private repos burn a small monthly minute pool and macOS minutes
cost 10x. Public is safe here because the repo is **source only** — the
dump, generated game code and any built IPA never go in it (see
`.gitignore` and README "The finale flow").

## 1. Download and unzip the project

1. Download `paper-mario-color-splash-ios-native.zip` to the Chromebook.
2. In the Files app, right-click the zip → **Extract all** (or double-click
   to open, then copy the folder out). You should get a folder containing
   `README.md`, `docs/`, `ios-shell/`, `cmake/`, `tools/`, `NOTICE.md`,
   `.gitignore`, and a hidden `.github/` folder.
3. Hidden folders: press **Ctrl + .** in Files to show hidden files so you
   can see `.github`. If you can't see it, that's fine — step 3 below has
   a fallback that recreates the workflow files by hand.

## 2. Create the repo

1. Go to github.com, sign in, click **+** (top right) → **New repository**.
2. Name it e.g. `paper-mario-color-splash-ios-native`.
3. Choose **Public**. Do **not** tick "Add a README" or .gitignore/license
   templates — the project already has them, and an empty repo makes the
   first upload cleaner.
4. Click **Create repository**. GitHub shows a quick-setup page with an
   "uploading an existing file" link — use that next.

## 3. Upload the files

1. Click **uploading an existing file** (or **Add file → Upload files**).
2. Open the extracted project folder in Files, select **everything inside
   it** (not the outer folder itself), and drag it onto the GitHub upload
   page. Wait for all files to list, then **Commit changes**.

**The `.github` caveat:** drag-and-drop sometimes skips hidden folders.
After committing, check the repo root on GitHub: you should see a
`.github` folder. If it's missing, recreate the four workflow files by
hand — for each of `ios-shell-check.yml`, `ios-toolchain-check.yml`,
`upstream-macos-build.yml`, `ios-shell-ipa.yml`:

1. **Add file → Create new file**.
2. In the filename box type `.github/workflows/ios-shell-check.yml`
   (typing the slashes creates the folders).
3. Open the same file from the extracted folder in a text editor, copy
   all, paste into GitHub's editor, **Commit changes**.
4. Repeat for the other workflow files.

Also verify `.gitignore` made it (it may be hidden in Files too; same
recreate-by-hand trick works, filename `.gitignore`).

## 4. Run the workflows

1. Open the repo's **Actions** tab. If GitHub asks, click
   **I understand my workflows, enable them**.
2. The push from your upload may already have started runs. You should
   see four workflows: **iOS shell check**, **iOS toolchain check**,
   **Upstream Paint Splash macOS build (no game code)**, and
   **iOS shell IPA (unsigned, no game code)**.
3. To run one manually: click its name in the left list →
   **Run workflow** → **Run workflow** (green button).
4. Click a run to watch it. Green tick = passed. Red X = failed; click
   the failed job, expand the red step, and copy the error text — that's
   what to send back for fixing. The upstream macOS build is the long one
   (first run builds LLVM; later runs use the cache).

What green means: the Swift shell typechecks against the iOS SDK, the
CMake iOS toolchain builds an arm64 static library, and upstream Paint
Splash's macOS target builds on GitHub's Mac. No game code is involved in
any of it. The shell IPA workflow does produce an installable app, but
it is the **shell only** (next section) — the game itself is the finale,
on a Mac you control, with your own dump.

## 5. Day-to-day from the Chromebook

- Edit files in GitHub's web editor (pencil icon) or upload replacements
  via **Add file → Upload files**; every push re-runs the checks.
- Never upload: your dump folder, `main.rpx`, `.wua` files, generated
  objects, or an IPA. If GitHub ever shows one in the upload list, stop
  and remove it before committing.

## 6. Get the shell IPA onto your iPhone (test build, no game yet)

The **iOS shell IPA** workflow bakes our own Swift shell — dump-import
UI, controller mapping, touch GamePad surface — into an **unsigned**
`ColorSplashShell-unsigned.ipa`. **No game files are baked in.** This is
not the game; it exists so you can prove sideloading works on your
iPhone 13 and test the shell's import picker, controller and touch
layouts. The finale IPA is different: at the end, on a Mac you control,
your own EUR dump's game code is precompiled and linked into the app,
assets import on-device, and that IPA is never shared or uploaded.

1. **Run it:** Actions tab → **iOS shell IPA (unsigned, no game code)**
   → **Run workflow**. It also runs automatically when shell files change.
2. **Download the artifact:** open the finished run, scroll to
   **Artifacts**, download `ColorSplashShell-unsigned-ipa` (a zip
   containing the `.ipa`). Chromebook or phone browser both work;
   artifacts are kept 30 days. Unzip it on the Windows PC.
3. **Sideload from the 1 GB Windows PC** (iloader recommended):
   - Install Apple's iTunes (or the Apple Devices app) first — iloader
     needs its USB drivers; you don't have to use iTunes itself.
   - Install iloader, plug in the iPhone by USB, tap **Trust** on the
     phone, sign in to iloader with your free Apple ID, pick the phone,
     and use **Import IPA** to install `ColorSplashShell-unsigned.ipa`.
     Sideloadly works the same way; SideStore can also install it and
     refresh it on-device afterwards.
   - On the iPhone: Settings → Privacy & Security → **Developer Mode**
     on (restart when asked), then Settings → General → VPN & Device
     Management → your Apple ID → **Trust**.
   - Free Apple ID limits: the app stops opening after **7 days**
     (refresh in SideStore or reinstall), max **3** sideloaded apps.
     Note the late-Dec-2026 sign-in breakage in some tools
     (`docs/BUILD_WITHOUT_MAC.md`): iloader 2.4.8+ is the fixed one.
4. **What to test in the shell:**
   - It opens to the status card over a slowly colour-cycling surface.
   - **Import your game dump** opens the Files picker. Try it with a
     dummy folder (empty `code`/`content`/`meta` folders) — it should
     complain about the missing `code/main.rpx`, which proves
     validation works. Don't import a real dump into the shell build;
     there's no runtime to run it yet.
   - Connect your Bluetooth controller: the status strip should name
     it and list buttons as you press them.
   - Switch the **GamePad layout** picker (hidden/strip/overlay/
     fullscreen) and drag on the touch surface — coordinates should
     update in GamePad pixels (854x480 space).
5. **What it does NOT do:** play the game. No runtime, no game code, no
   assets. If it installs and the checks above pass, the whole
   sign/sideload path is proven for the finale IPA later.
