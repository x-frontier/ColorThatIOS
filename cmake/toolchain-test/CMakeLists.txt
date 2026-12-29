# Tiny dummy project proving cmake/ios.toolchain.cmake can configure and
# build a static library for arm64-apple-ios in CI. No game code, ever.
cmake_minimum_required(VERSION 3.20)
project(ios_toolchain_test LANGUAGES CXX)

if(NOT CMAKE_SYSTEM_NAME STREQUAL "iOS")
  message(FATAL_ERROR "Expected CMAKE_SYSTEM_NAME=iOS, got '${CMAKE_SYSTEM_NAME}'")
endif()

add_library(toolchain_test STATIC toolchain_test.cpp)
target_compile_features(toolchain_test PUBLIC cxx_std_17)
