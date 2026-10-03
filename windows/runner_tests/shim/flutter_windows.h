// Test shim replacing <flutter_windows.h> for the runner sources that are
// compiled into the smoke tests (win32_window.cpp, utils.cpp).
//
// The real header declares the engine entry points __declspec(dllimport),
// which makes the linker look for __imp_-prefixed symbols in the engine's
// import library. The smoke tests run without the engine DLL: the two entry
// points the runner actually touches are declared here with plain linkage
// and implemented as stubs in runner_tests.cpp. The shim directory comes
// first in the include path, so the angle-bracket include resolves here.

#pragma once

#include <windows.h>

extern "C" {

// Stubbed to 96 in runner_tests.cpp, keeping scale-dependent assertions
// deterministic.
UINT FlutterDesktopGetDpiForMonitor(HMONITOR monitor);

// No-op stub in runner_tests.cpp.
void FlutterDesktopResyncOutputStreams();

}  // extern "C"
