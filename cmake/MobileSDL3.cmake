include(FetchContent)

# SDL 3.5.0 development snapshot with the upstream HarmonyOS backend.
FetchContent_Declare(
  SDL3
  URL https://codeload.github.com/libsdl-org/SDL/tar.gz/8cf35e7ceec72bc40281d9165a5684bf67fa3247
  URL_HASH SHA256=383543a61be80483c36487875ff4f15d853db090bb8610b1ced59cdcfc97d422
)

set(SDL_TEST_LIBRARY OFF)
set(SDL_TESTS OFF)
set(SDL_EXAMPLES OFF)
set(SDL_INSTALL OFF)
if(ANDROID)
  set(SDL_STATIC ON)
  set(SDL_SHARED OFF)
  set(SDL_ANDROID_JAR OFF)
  set(SDL_HIDAPI OFF)
elseif(OHOS)
  set(SDL_STATIC OFF)
  set(SDL_SHARED ON)
endif()

FetchContent_MakeAvailable(SDL3)

if(OHOS)
  set_property(TARGET SDL3-shared PROPERTY VERSION)
  set_property(TARGET SDL3-shared PROPERTY SOVERSION)
  # The SDL host shares the entry module with the lobby and needs its own page.
  set(SDL3_OHOS_CORE "${sdl3_SOURCE_DIR}/src/core/openharmony/SDL_openharmony.c")
  file(READ "${SDL3_OHOS_CORE}" SDL3_OHOS_CONTENT)
  string(REPLACE "\"pages/Index\"" "\"pages/Game\"" SDL3_OHOS_CONTENT "${SDL3_OHOS_CONTENT}")
  set(SDL3_OHOS_GENERATED "${sdl3_BINARY_DIR}/SDL_openharmony_ddnet.c")
  file(CONFIGURE OUTPUT "${SDL3_OHOS_GENERATED}" CONTENT "${SDL3_OHOS_CONTENT}" @ONLY)
  set_source_files_properties("${SDL3_OHOS_CORE}" TARGET_DIRECTORY SDL3-shared PROPERTIES HEADER_FILE_ONLY TRUE)
  target_sources(SDL3-shared PRIVATE "${SDL3_OHOS_GENERATED}")
  target_include_directories(SDL3-shared PRIVATE "${sdl3_SOURCE_DIR}/src/core/openharmony")
endif()
