@echo off
rem Finale link without a Mac: ld64.lld final link + bundle assembly.
rem Windows twin of link-finale.sh -- keep the two in sync.
rem
rem Inputs (environment variables, all local; game objects never leave
rem this PC):
rem   PARTIAL_O      shell+runtime+SDL3+MoltenVK partial link (ld -r)
rem                  from GitHub Actions (weak-empty-table build is
rem                  fine for the link/sign spike)
rem   GAME_OBJ_DIR   directory of recompiled m_<hash>.o (omit for spike)
rem   REGISTRATION_O generated registration unit object (omit for spike)
rem   STUBS_DIR      stub sysroot from generate_stubs.py
rem   INFO_PLIST     ios-shell\Resources\Info.plist
rem Optional: APP_NAME, OUT_IPA, LD64_LLD, DEPLOYMENT_TARGET, PYTHON
rem Output: unsigned IPA.  Signing is a manual ESign step on the phone;
rem this script never signs and never uploads anything.
setlocal EnableDelayedExpansion

if "%APP_NAME%"=="" set APP_NAME=ColorSplashShell
if "%OUT_IPA%"=="" set OUT_IPA=dist\ColorSplash-unsigned.ipa
if "%LD64_LLD%"=="" set LD64_LLD=ld64.lld
if "%DEPLOYMENT_TARGET%"=="" set DEPLOYMENT_TARGET=17.0
if "%PYTHON%"=="" set PYTHON=py -3

if "%PARTIAL_O%"=="" goto :missing
if not exist "%PARTIAL_O%" goto :missing
if "%STUBS_DIR%"=="" goto :missing
if not exist "%STUBS_DIR%" goto :missing
if "%INFO_PLIST%"=="" goto :missing
if not exist "%INFO_PLIST%" goto :missing

where %LD64_LLD% >nul 2>&1 || (
  echo ERROR: %LD64_LLD% not found ^(LLVM 19+ required^) 1>&2
  exit /b 1
)
rem ld64.lld ^<= 18 miswires ObjC selector stubs; check the major version.
for /f "tokens=*" %%V in ('%LD64_LLD% --version ^| findstr /r "[0-9]"') do (
  echo ==^> %%V
  goto :ver_done
)
:ver_done
rem (Version parsing in batch is fragile; the .sh script enforces 19+.
rem  Verify manually that the line above says 19 or newer.)

if exist "%STUBS_DIR%\unknown-symbols.txt" (
  echo ERROR: unclassified symbols in %STUBS_DIR%\unknown-symbols.txt 1>&2
  echo Pin them with generate_stubs.py --map, do not guess. 1>&2
  exit /b 1
)

rem The plist is copied verbatim into the .app, so its
rem CFBundleExecutable must name the binary we link (%APP_NAME%) and
rem its MinimumOSVersion must match the deployment target, or the
rem signed app will not launch. Fail before linking, not after ESign.
%PYTHON% "%~dp0check_info_plist.py" "%INFO_PLIST%" "%APP_NAME%" "%DEPLOYMENT_TARGET%"
if errorlevel 1 (
  echo ERROR: INFO_PLIST does not match APP_NAME/DEPLOYMENT_TARGET 1>&2
  exit /b 1
)

rem Force-keep the shell-runtime bridge: RuntimeBridge.swift resolves
rem these via dlsym, so -dead_strip would drop them without -u.
rem -export_dynamic puts them in the dynamic symbol table for
rem dlsym(RTLD_DEFAULT).  Keep in sync with RuntimeBridge.swift and
rem link-finale.sh.
set FORCE_KEEP=
for %%S in (ps_ios_start ps_ios_started ps_ios_set_surface ^
  ps_ios_set_layout ps_ios_set_pad ps_ios_set_touch ps_ios_set_paused ^
  ps_ios_memory_warning ps_ios_save_on_leave ps_ios_writes_pending ^
  ps_ios_set_resolution_scale ps_ios_extract_wua ^
  g_recomp_funcs g_recomp_func_count g_recomp_imports ^
  g_recomp_import_count g_recomp_entry_point) do (
  set FORCE_KEEP=!FORCE_KEEP! -u _%%S
)

set GAME_OBJECTS=
if not "%GAME_OBJ_DIR%"=="" (
  if not exist "%GAME_OBJ_DIR%" (
    echo ERROR: GAME_OBJ_DIR not found: %GAME_OBJ_DIR% 1>&2
    exit /b 1
  )
  for /r "%GAME_OBJ_DIR%" %%F in (*.o) do set GAME_OBJECTS=!GAME_OBJECTS! "%%F"
  if "!GAME_OBJECTS!"=="" (
    echo ERROR: no .o files in %GAME_OBJ_DIR% 1>&2
    exit /b 1
  )
  echo ==^> game objects linked locally only, never uploaded
)
set REG_OBJECTS=
if not "%REGISTRATION_O%"=="" (
  if not exist "%REGISTRATION_O%" (
    echo ERROR: REGISTRATION_O not found: %REGISTRATION_O% 1>&2
    exit /b 1
  )
  set REG_OBJECTS="%REGISTRATION_O%"
)

rem Every generated .tbd, passed explicitly: no SDK content involved.
set TBDS=
for /r "%STUBS_DIR%" %%F in (*.tbd) do set TBDS=!TBDS! "%%F"
if "!TBDS!"=="" (
  echo ERROR: no .tbd stubs under %STUBS_DIR% 1>&2
  exit /b 1
)

set WORK=%TEMP%\colorsplash-finale-%RANDOM%
set APP_DIR=%WORK%\Payload\%APP_NAME%.app
mkdir "%APP_DIR%" || exit /b 1
for %%D in ("%OUT_IPA%") do if not exist "%%~dpD" mkdir "%%~dpD"

echo ==^> Final link ^(arm64, iOS %DEPLOYMENT_TARGET%^)
%LD64_LLD% ^
  -arch arm64 ^
  -platform_version ios %DEPLOYMENT_TARGET% %DEPLOYMENT_TARGET% ^
  -e _main ^
  -dead_strip ^
  -export_dynamic ^
  -ObjC ^
  %FORCE_KEEP% ^
  -map "%WORK%\link-map.txt" ^
  -o "%APP_DIR%\%APP_NAME%" ^
  "%PARTIAL_O%" %REG_OBJECTS% %GAME_OBJECTS% %TBDS%
if errorlevel 1 (
  echo ERROR: ld64.lld failed -- see output above. 1>&2
  echo Work dir kept for inspection: %WORK% 1>&2
  exit /b 1
)

rem Link-map sanity: every force-kept symbol must have survived
rem dead-strip (same list as FORCE_KEEP above; link-finale.sh checks
rem its full list too).
for %%S in (ps_ios_start ps_ios_started ps_ios_set_surface ^
  ps_ios_set_layout ps_ios_set_pad ps_ios_set_touch ps_ios_set_paused ^
  ps_ios_memory_warning ps_ios_save_on_leave ps_ios_writes_pending ^
  ps_ios_set_resolution_scale ps_ios_extract_wua ^
  g_recomp_funcs g_recomp_func_count g_recomp_imports ^
  g_recomp_import_count g_recomp_entry_point) do (
  findstr /c:"_%%S" "%WORK%\link-map.txt" >nul || (
    echo ERROR: _%%S missing from link map -- force-keep failed 1>&2
    exit /b 1
  )
)
echo ==^> Link map OK ^(ps_ios_* present^)

echo ==^> Assembling %APP_NAME%.app
copy /y "%INFO_PLIST%" "%APP_DIR%\Info.plist" >nul || exit /b 1
> "%APP_DIR%\PkgInfo" <nul set /p "=APPL????"
rem No _CodeSignature, no embedded entitlements: unsigned by design.
rem increased-memory-limit only survives ESign signing if the
rem provisioning profile authorizes it (docs\FINALE_WINDOWS.md).

if exist "%OUT_IPA%" del "%OUT_IPA%"
echo ==^> Zipping %OUT_IPA%
%PYTHON% -c "import pathlib,sys,zipfile; w=pathlib.Path(sys.argv[1]); z=zipfile.ZipFile(sys.argv[2],'w',zipfile.ZIP_DEFLATED); [z.write(p,p.relative_to(w)) for p in sorted((w/'Payload').rglob('*')) if p.is_file()]; z.close()" "%WORK%" "%OUT_IPA%"
if not exist "%OUT_IPA%" (
  echo ERROR: IPA was not created 1>&2
  exit /b 1
)
dir "%OUT_IPA%"
rmdir /s /q "%WORK%"

echo Done: %OUT_IPA% ^(UNSIGNED; contains recompiled game code if game
echo objects were linked -- never distribute or upload it^).
echo.
echo Next, manual ESign step on the iPhone:
echo   1. Copy the IPA to the phone ^(Files app / local transfer only^).
echo   2. ESign -^> import IPA -^> sign with your standard certificate
echo      ^(bundle id must match the provisioning profile if explicit;
echo      do not strip entitlements the profile authorizes^).
echo   3. Install, launch, import your Europe .wua in-app for assets.
exit /b 0

:missing
echo ERROR: set PARTIAL_O, STUBS_DIR and INFO_PLIST first. 1>&2
exit /b 1
