#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include <string>
#include <vector>

#include "app_arguments.h"
#include "flutter_window.h"
#include "utils.h"

using app_arguments::kWindowedHeight;
using app_arguments::kWindowedWidth;

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins. A failure (RPC_E_CHANGED_MODE when something already initialised
  // this thread with another apartment model) would break the file dialogs
  // later, so say so instead of continuing silently.
  const HRESULT com_result =
      ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
  // CoUninitialize pairs with a *successful* CoInitializeEx only: calling it
  // after a failure (another apartment model already initialised this
  // thread) would shut COM down for whoever initialised it.
  const bool com_initialized = SUCCEEDED(com_result);
  if (!com_initialized) {
    OutputDebugStringW(
        L"CoInitializeEx failed; the folder picker may not work.\n");
  }

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  // --windowed starts in a centred 1152x720 window instead of the default
  // borderless full screen.
  const bool windowed = app_arguments::Windowed(command_line_arguments);

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(kWindowedWidth, kWindowedHeight);
  // The title is written with \u escapes so that this file stays pure ASCII
  // and MSVC cannot mis-decode it (it means "\u672C\u5730\u5A92\u4F53\u4E2D\u5FC3").
  if (!window.Create(L"\u672C\u5730\u5A92\u4F53\u4E2D\u5FC3", origin, size)) {
    if (com_initialized) {
      ::CoUninitialize();
    }
    return EXIT_FAILURE;
  }
  if (windowed) {
    window.CenterOnScreen();
  } else {
    window.SetFullscreen(true);
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  if (com_initialized) {
    ::CoUninitialize();
  }
  return EXIT_SUCCESS;
}
