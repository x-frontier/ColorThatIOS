# Minimal iOS CMake toolchain for the Paint Splash runtime target.
#
# STATUS: authored without a Mac; validated by
# .github/workflows/ios-toolchain-check.yml, which builds
# cmake/toolchain-test/ (a trivial static lib) with this file in CI.
# See docs/IOS_TARGET.md.
# Intended use, on a Mac or GitHub-hosted macOS runner:
#
#   cmake -S . -B build/ios -G Ninja -DCMAKE_BUILD_TYPE=Release \
#     -DCMAKE_TOOLCHAIN_FILE=cmake/ios.toolchain.cmake \
#     -DPAINTSPLASH_IOS=ON -DGLSLC=/path/to/glslc
#
# Builds runtime code only. Never point this at a tree containing a game
# dump or generated game code in CI.

set(CMAKE_SYSTEM_NAME iOS)
set(CMAKE_SYSTEM_PROCESSOR arm64)

# Cross-compile checks must not try to link/sign/run an iOS executable on
# the build Mac; a static library proves the compiler works.
set(CMAKE_TRY_COMPILE_TARGET_TYPE STATIC_LIBRARY)

# No code signing for compile-only CI builds; signing happens at the
# finale, with the builder's own team, on a Mac they control.
set(CMAKE_XCODE_ATTRIBUTE_CODE_SIGNING_ALLOWED "NO")

# Deployment target: shell/runtime floor. MoltenVK 1.4.2 needs iOS 15+;
# 17.0 matches the shell typecheck. Test device runs iOS 27.2.1.
if(NOT DEFINED CMAKE_OSX_DEPLOYMENT_TARGET)
  set(CMAKE_OSX_DEPLOYMENT_TARGET "17.0" CACHE STRING "iOS deployment target")
endif()
set(CMAKE_OSX_ARCHITECTURES "arm64" CACHE STRING "iOS architectures")

# Resolve the iOS SDK sysroot through xcrun (full Xcode required).
execute_process(
  COMMAND xcrun --sdk iphoneos --show-sdk-path
  OUTPUT_VARIABLE _ios_sdk_path
  OUTPUT_STRIP_TRAILING_WHITESPACE
  RESULT_VARIABLE _ios_xcrun_result)
if(NOT _ios_xcrun_result EQUAL 0 OR NOT _ios_sdk_path)
  message(FATAL_ERROR
    "Could not locate the iPhoneOS SDK via xcrun. "
    "This toolchain needs a Mac with full Xcode installed.")
endif()
set(CMAKE_OSX_SYSROOT "${_ios_sdk_path}" CACHE PATH "iOS SDK sysroot")

# Cross-compiling: find libraries/headers in the sysroot and in
# FetchContent build trees, never host (macOS) libraries. Programs
# (glslc, ninja helpers) still come from the host.
set(CMAKE_FIND_ROOT_PATH "${_ios_sdk_path}")
set(CMAKE_FIND_ROOT_PATH_MODE_PROGRAM NEVER)
set(CMAKE_FIND_ROOT_PATH_MODE_LIBRARY ONLY)
set(CMAKE_FIND_ROOT_PATH_MODE_INCLUDE ONLY)
set(CMAKE_FIND_ROOT_PATH_MODE_PACKAGE ONLY)

# Static libraries only: the app is one signed bundle; no dylib rpath games.
set(BUILD_SHARED_LIBS OFF CACHE BOOL "Build static libraries for iOS")

# Marker for project CMake code to branch on.
set(PAINTSPLASH_IOS_TOOLCHAIN ON)
