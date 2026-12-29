# SDL3 + MoltenVK static-link smoke test for arm64-apple-ios (Phase 2 spike).
# Pins match docs/IOS_TARGET.md / upstream Paint Splash 34b382e.
# Configure (Mac / GitHub macOS runner, no game code):
#   cmake -S spikes/sdl3-moltenvk -B build/spike -G Ninja \
#     -DCMAKE_BUILD_TYPE=Release \
#     -DCMAKE_TOOLCHAIN_FILE=$PWD/cmake/ios.toolchain.cmake
#   cmake --build build/spike
# Produces an unsigned ios-arm64 executable: compile+link proof only.
cmake_minimum_required(VERSION 3.20)
project(sdl3_moltenvk_spike C CXX)
set(CMAKE_C_STANDARD 11)
set(CMAKE_CXX_STANDARD 20)

include(FetchContent)
if(POLICY CMP0135)
  cmake_policy(SET CMP0135 NEW)
endif()

# SDL3 3.4.22, static (same pin/hash as upstream cmake/desktop.cmake)
set(SDL_STATIC ON CACHE BOOL "" FORCE)
set(SDL_SHARED OFF CACHE BOOL "" FORCE)
foreach(o SDL_TEST_LIBRARY SDL_TESTS SDL_EXAMPLES SDL_INSTALL SDL_CAMERA)
  set(${o} OFF CACHE BOOL "" FORCE)
endforeach()
FetchContent_Declare(SDL3
  URL https://github.com/libsdl-org/SDL/releases/download/release-3.4.22/SDL3-3.4.22.tar.gz
  URL_HASH SHA256=60311d7eb782ba4db8dcf29c01c25e04071973a464a31dd96016dcdbe3ec9427)

# MoltenVK 1.4.2 iOS tarball (upstream uses the macOS tarball; same release).
# Hash computed from the official KhronosGroup release asset 2026-12-29.
FetchContent_Declare(moltenvk
  URL https://github.com/KhronosGroup/MoltenVK/releases/download/v1.4.2/MoltenVK-ios.tar
  URL_HASH SHA256=b5d947b1660e6e9fed40b9cd2387e160aaab9e80b775c0cef7e14059405178c1
  SOURCE_SUBDIR none)

# Vulkan-Headers + volk vulkan-sdk-1.4.370.0 (upstream pins/hashes)
FetchContent_Declare(vulkan_headers
  URL https://github.com/KhronosGroup/Vulkan-Headers/archive/refs/tags/vulkan-sdk-1.4.370.0.tar.gz
  URL_HASH SHA256=e5c30210ffe513138552c12f5e3cc98224c9982df6ed93a4b7c76e7a8524ac1e
  SOURCE_SUBDIR none)
FetchContent_Declare(volk
  URL https://github.com/zeux/volk/archive/refs/tags/vulkan-sdk-1.4.370.0.tar.gz
  URL_HASH SHA256=95a1baa6c87a59da748f16a8aa96e44e6b2a5ae37d5e4969d6a00f39a0024292
  SOURCE_SUBDIR none)

FetchContent_MakeAvailable(SDL3 moltenvk vulkan_headers volk)

# FetchContent strips a single top-level archive dir, so the slice may sit
# at MoltenVK/static/... or MoltenVK/MoltenVK/static/... under SOURCE_DIR
# depending on tarball layout; resolve robustly instead of hard-coding.
# (Same fix as patches/paintsplash 0001 in cmake/ios.cmake, 047d27f.)
file(GLOB_RECURSE MOLTENVK_CANDIDATES
  "${moltenvk_SOURCE_DIR}/*/MoltenVK.xcframework/ios-arm64/libMoltenVK.a")
list(APPEND MOLTENVK_CANDIDATES
  "${moltenvk_SOURCE_DIR}/MoltenVK/static/MoltenVK.xcframework/ios-arm64/libMoltenVK.a"
  "${moltenvk_SOURCE_DIR}/MoltenVK/MoltenVK/static/MoltenVK.xcframework/ios-arm64/libMoltenVK.a")
set(MOLTENVK_IOS_LIB "")
foreach(cand IN LISTS MOLTENVK_CANDIDATES)
  if(EXISTS "${cand}")
    set(MOLTENVK_IOS_LIB "${cand}")
    break()
  endif()
endforeach()
if(NOT MOLTENVK_IOS_LIB)
  file(GLOB_RECURSE _mvk_all "${moltenvk_SOURCE_DIR}/libMoltenVK.a" "${moltenvk_SOURCE_DIR}/*/libMoltenVK.a")
  message(FATAL_ERROR "MoltenVK iOS static slice not found under ${moltenvk_SOURCE_DIR}; libMoltenVK.a files present: ${_mvk_all}")
endif()
message(STATUS "MoltenVK iOS static slice: ${MOLTENVK_IOS_LIB}")

add_executable(sdl3_moltenvk_spike main.cpp ${volk_SOURCE_DIR}/volk.c)
target_include_directories(sdl3_moltenvk_spike PRIVATE
  ${volk_SOURCE_DIR} ${vulkan_headers_SOURCE_DIR}/include)
target_compile_definitions(sdl3_moltenvk_spike PRIVATE
  VK_NO_PROTOTYPES VK_USE_PLATFORM_METAL_EXT)
# SDL3::SDL3 carries its own iOS framework deps; MoltenVK static needs these.
target_link_libraries(sdl3_moltenvk_spike PRIVATE
  SDL3::SDL3 ${MOLTENVK_IOS_LIB}
  "-framework Metal" "-framework Foundation" "-framework QuartzCore"
  "-framework CoreGraphics" "-framework IOSurface" "-framework UIKit")
