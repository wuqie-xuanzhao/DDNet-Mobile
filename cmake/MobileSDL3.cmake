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
