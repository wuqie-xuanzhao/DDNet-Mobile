cmake_minimum_required(VERSION 3.24)
project(DDNetHarmonySDL LANGUAGES C CXX)

if(NOT OHOS)
  message(FATAL_ERROR "Use the OpenHarmony SDK CMake and ohos.toolchain.cmake with OHOS_COMPATIBLE_SDK_VERSION=16.0.0 or newer.")
endif()

include(../../../cmake/MobileSDL3.cmake)
