set(HARMONY_ENTRY_DIR "${CMAKE_CURRENT_LIST_DIR}/lobby/entry")
set(HARMONY_LIB_DIR "${HARMONY_ENTRY_DIR}/libs/${OHOS_ARCH}")
execute_process(
  COMMAND "${CMAKE_CXX_COMPILER}" "--target=${CMAKE_CXX_COMPILER_TARGET}" --print-file-name=libc++_shared.so
  OUTPUT_VARIABLE HARMONY_LIBCXX
  OUTPUT_STRIP_TRAILING_WHITESPACE
  RESULT_VARIABLE HARMONY_LIBCXX_RESULT
)
if(NOT HARMONY_LIBCXX_RESULT EQUAL 0 OR NOT IS_ABSOLUTE "${HARMONY_LIBCXX}" OR NOT EXISTS "${HARMONY_LIBCXX}")
  message(FATAL_ERROR "Could not find libc++_shared.so for ${CMAKE_CXX_COMPILER_TARGET}")
endif()

add_custom_target(harmony-stage-client
  COMMAND ${CMAKE_COMMAND} -E make_directory "${HARMONY_LIB_DIR}"
  COMMAND ${CMAKE_COMMAND} -E copy_if_different
    "$<TARGET_FILE:game-client>" "$<TARGET_FILE:SDL3-shared>" "${HARMONY_LIBCXX}" "${HARMONY_LIB_DIR}"
  COMMAND ${CMAKE_COMMAND} -E copy_directory
    "${PROJECT_SOURCE_DIR}/data" "${HARMONY_ENTRY_DIR}/src/main/resources/rawfile/engine/data"
  COMMAND ${CMAKE_COMMAND} -E copy_directory
    "${PROJECT_SOURCE_DIR}/data/editor/entities_clear" "${HARMONY_ENTRY_DIR}/src/main/resources/rawfile/engine/data/mapres/entities_clear"
  COMMAND ${CMAKE_COMMAND} -E copy_if_different
    "${PROJECT_SOURCE_DIR}/data/editor/speed_arrow_array.png" "${HARMONY_ENTRY_DIR}/src/main/resources/rawfile/engine/data/mapres"
  COMMAND ${CMAKE_COMMAND} -E rm -rf
    "${HARMONY_ENTRY_DIR}/src/main/resources/rawfile/engine/data/editor"
    "${HARMONY_ENTRY_DIR}/src/main/resources/rawfile/engine/data/maps"
    "${HARMONY_ENTRY_DIR}/src/main/resources/rawfile/engine/data/maps7"
  COMMAND ${CMAKE_COMMAND} -E rm -f "${HARMONY_ENTRY_DIR}/src/main/resources/rawfile/engine/data/autoexec_server.cfg"
  DEPENDS game-client SDL3-shared
  VERBATIM
)
