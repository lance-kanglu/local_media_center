cmake_minimum_required(VERSION 3.14)
project(runner_tests LANGUAGES CXX)

# Standalone smoke-test target for the C++ runner shell. It is deliberately
# NOT referenced from the Flutter build (windows/CMakeLists.txt): `flutter
# build windows` must stay untouched, and this target is only built and run
# via utils/smoke_shell.ps1.

set(RUNNER_DIR "${CMAKE_CURRENT_SOURCE_DIR}/../runner")
set(SHIM_DIR "${CMAKE_CURRENT_SOURCE_DIR}/shim")
# flutter_windows.h lives in the ephemeral dir, which appears after
# `flutter pub get` (any flutter build does it too). The two engine entry
# points it declares are stubbed out in runner_tests.cpp, so the engine DLL
# itself is never needed.
set(FLUTTER_EPHEMERAL_DIR "${CMAKE_CURRENT_SOURCE_DIR}/../flutter/ephemeral")

add_executable(runner_tests
  "runner_tests.cpp"
  "${RUNNER_DIR}/utils.cpp"
  "${RUNNER_DIR}/win32_window.cpp"
)

# The shim dir comes first: its flutter_windows.h replaces the real header
# and declares the two engine entry points with plain (non-dllimport)
# linkage, so runner_tests.cpp can implement them as local stubs. Wiring the
# real header up via FLUTTER_DESKTOP_LIBRARY does NOT work — the call sites
# go through __imp_ import stubs and the link fails with LNK2019.
target_include_directories(runner_tests PRIVATE
  "${SHIM_DIR}"
  "${RUNNER_DIR}"
  "${FLUTTER_EPHEMERAL_DIR}"
)

target_link_libraries(runner_tests PRIVATE "dwmapi.lib")
target_compile_definitions(runner_tests PRIVATE "NOMINMAX" "UNICODE" "_UNICODE")
set_property(TARGET runner_tests PROPERTY CXX_STANDARD 17)
set_property(TARGET runner_tests PROPERTY CXX_STANDARD_REQUIRED ON)

if(MSVC)
  target_compile_options(runner_tests PRIVATE "/W4")
endif()
