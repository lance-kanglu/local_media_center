#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include <cctype>
#include <string>
#include <vector>

#include "flutter_window.h"
#include "utils.h"

namespace {

// Logical size of the window (title bar and borders included, as CreateWindow
// takes the whole window rectangle); Win32Window::Create scales it to the
// monitor DPI. At 200% display scaling that is 2304 x 1440 physical pixels and
// a 1139 x 684.5 logical client area.
constexpr unsigned int kWindowedWidth = 1152;
constexpr unsigned int kWindowedHeight = 720;

// True if |arguments| contains |flag| (compared case-insensitively).
bool HasFlag(const std::vector<std::string>& arguments, const char* flag) {
  const std::string wanted = flag;
  for (const std::string& argument : arguments) {
    std::string lowered;
    lowered.reserve(argument.size());
    for (const char character : argument) {
      lowered.push_back(
          static_cast<char>(::tolower(static_cast<unsigned char>(character))));
    }
    if (lowered == wanted) {
      return true;
    }
  }
  return false;
}

}  // namespace

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  // --windowed starts in a centred 1152x720 window instead of the default
  // borderless full screen. The flag is only consumed here; the Dart side
  // ignores anything starting with a dash so that the path/title argument
  // still works.
  const bool windowed = HasFlag(command_line_arguments, "--windowed");

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(kWindowedWidth, kWindowedHeight);
  // The title is written with \u escapes so that this file stays pure ASCII
  // and MSVC cannot mis-decode it (it means "\u672C\u5730\u5A92\u4F53\u4E2D\u5FC3").
  if (!window.Create(L"\u672C\u5730\u5A92\u4F53\u4E2D\u5FC3", origin, size)) {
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

  ::CoUninitialize();
  return EXIT_SUCCESS;
}
