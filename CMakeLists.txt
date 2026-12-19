cmake_minimum_required(VERSION 3.20)
project(bot_game LANGUAGES CXX)
set(WASM_VM_DIR "" CACHE PATH "Path to wasm_vm")
find_program(ROBOT_CLANG clang REQUIRED)
add_subdirectory("${WASM_VM_DIR}" simulator EXCLUDE_FROM_ALL)
add_executable(bot_motor_host motor_host.cpp motor_session.cpp)
target_link_libraries(bot_motor_host PRIVATE robot_sim_core)
target_include_directories(bot_motor_host PRIVATE "${WASM_VM_DIR}/sdk")
set_target_properties(bot_motor_host PROPERTIES RUNTIME_OUTPUT_DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}/bin/$<0:>")
add_custom_target(bot_motor_guest
  COMMAND "${CMAKE_COMMAND}" -E make_directory "${CMAKE_CURRENT_SOURCE_DIR}/bin"
  COMMAND "${CMAKE_COMMAND}" -E make_directory "${CMAKE_CURRENT_SOURCE_DIR}/guest_sdk/include/robot_sim"
  COMMAND "${CMAKE_COMMAND}" -E copy_directory "${WASM_VM_DIR}/sdk/c" "${CMAKE_CURRENT_SOURCE_DIR}/guest_sdk/c"
  COMMAND "${CMAKE_COMMAND}" -E copy_if_different "${WASM_VM_DIR}/include/robot_sim/mock_registers.h"
    "${CMAKE_CURRENT_SOURCE_DIR}/guest_sdk/include/robot_sim/mock_registers.h"
  COMMAND "${CMAKE_COMMAND}" -E copy_if_different "${WASM_VM_DIR}/include/robot_sim/sensor_registers.h"
    "${CMAKE_CURRENT_SOURCE_DIR}/guest_sdk/include/robot_sim/sensor_registers.h"
  COMMAND "${CMAKE_COMMAND}" -DCLANG=${ROBOT_CLANG}
    -DSOURCE=${CMAKE_CURRENT_SOURCE_DIR}/drive.c -DOUTPUT=${CMAKE_CURRENT_SOURCE_DIR}/bin/drive.wasm
    -P "${WASM_VM_DIR}/sdk/c/build_guest.cmake"
  COMMAND "${CMAKE_COMMAND}" -DCLANG=${ROBOT_CLANG}
    -DSOURCE=${CMAKE_CURRENT_SOURCE_DIR}/collect.c -DOUTPUT=${CMAKE_CURRENT_SOURCE_DIR}/bin/collect.wasm
    -P "${WASM_VM_DIR}/sdk/c/build_guest.cmake"
  VERBATIM)
add_dependencies(bot_motor_host bot_motor_guest)



