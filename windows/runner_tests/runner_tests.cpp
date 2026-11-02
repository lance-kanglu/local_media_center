// Smoke tests for the C++ runner shell (windows/runner).
//
// Covered here, without launching Flutter at all:
//   1. app_arguments: flag matching for --windowed (the runner's only
//      consumed flag; the positional path/title argument must not be mistaken
//      for a flag).
//   2. utils: Utf8FromUtf16 round trips (paths with Chinese reach the Dart
//      side through this conversion).
//   3. win32_window on a real hidden window: the borderless full screen
//      toggle (style save/restore and monitor-sized rect), the Alt+Enter
//      message path, the minimum window size, and CenterOnScreen.
//
// The file stays pure ASCII (write Chinese as \u escapes) so that MSVC cannot
// mis-decode it, mirroring main.cpp. Build and run via utils/smoke_shell.ps1.

#include <windows.h>

#include <cstdio>
#include <string>
#include <vector>

#include "app_arguments.h"
#include "utils.h"
#include "win32_window.h"

// Stub implementations for the two engine entry points the runner references
// (declared with plain linkage in shim/flutter_windows.h, so no engine import
// library is involved). DPI is pinned to 96 so the scale-dependent assertions
// are deterministic.
extern "C" UINT FlutterDesktopGetDpiForMonitor(HMONITOR monitor) {
  (void)monitor;
  return 96;
}

extern "C" void FlutterDesktopResyncOutputStreams() {}

namespace {

int g_checks = 0;
int g_failures = 0;

#define CHECK(condition)                                              \
  do {                                                                \
    ++g_checks;                                                       \
    if (!(condition)) {                                               \
      ++g_failures;                                                   \
      std::printf("FAIL %s:%d  %s\n", __FILE__, __LINE__, #condition); \
    }                                                                 \
  } while (0)

bool SameRect(const RECT& a, const RECT& b) {
  return a.left == b.left && a.top == b.top && a.right == b.right &&
         a.bottom == b.bottom;
}

void TestAppArguments() {
  using app_arguments::HasFlag;
  using app_arguments::Windowed;

  // Positional arguments keep their Chinese titles (written as \u escapes so
  // this file stays pure ASCII, mirroring main.cpp).
  const char kTitlePath[] =
      "D:\\lib\\[2018.10] SSSS.\u53E4\u7ACB\u7279";
  const char kSeriesFlag[] = "--series=\u798F\u97F3\u6218\u58EB";
  const char kEntryPath[] =
      "D:\\\u8D44\u6E90\\[03] \u5174\u8DA3\\\u52A8\u753B"
      "\\[2018.10] SSSS.\u53E4\u7ACB\u7279 [TRIGGER]";

  CHECK(HasFlag({"--windowed"}, "--windowed"));
  CHECK(HasFlag({"--Windowed"}, "--windowed"));
  CHECK(HasFlag({kTitlePath, "--windowed"}, "--windowed"));
  CHECK(!HasFlag({}, "--windowed"));
  CHECK(!HasFlag({"--windowedx"}, "--windowed"));
  CHECK(!HasFlag({"-windowed"}, "--windowed"));
  CHECK(Windowed({"--WINDowed"}));
  // The positional argument is consumed on the Dart side; a dash-prefixed one
  // is treated as an option and never as a title.
  CHECK(!Windowed({kSeriesFlag}));
  CHECK(Windowed({kEntryPath, "--windowed"}));
}

void TestUtf8FromUtf16() {
  // L"..." is the app's window title; the expected bytes are its UTF-8 form.
  CHECK(Utf8FromUtf16(L"\u672C\u5730\u5A92\u4F53\u4E2D\u5FC3") ==
        std::string(
            "\xE6\x9C\xAC\xE5\x9C\xB0\xE5\xAA\x92\xE4\xBD\x93\xE4\xB8\xAD"
            "\xE5\xBF\x83"));
  CHECK(Utf8FromUtf16(nullptr).empty());
  CHECK(Utf8FromUtf16(L"").empty());
  CHECK(Utf8FromUtf16(L"plain.mp4") == "plain.mp4");
}

void TestWindow() {
  Win32Window window;
  CHECK(window.Create(L"runner-tests", Win32Window::Point(10, 10),
                      Win32Window::Size(app_arguments::kWindowedWidth,
                                        app_arguments::kWindowedHeight)));
  HWND hwnd = window.GetHandle();
  CHECK(hwnd != nullptr);
  if (hwnd == nullptr) {
    return;
  }

  // Created hidden as a normal overlapped window: caption and borders present.
  RECT before{};
  CHECK(GetWindowRect(hwnd, &before) != 0);
  DWORD style = static_cast<DWORD>(GetWindowLongPtrW(hwnd, GWL_STYLE));
  CHECK((style & WS_CAPTION) == WS_CAPTION);

  // Alt+Enter (WM_SYSKEYDOWN, context bit 29 set = Alt held) enters full
  // screen: captionless popup sized to the whole monitor.
  const LPARAM alt_enter = (LPARAM)(0x20000001);
  SendMessageW(hwnd, WM_SYSKEYDOWN, VK_RETURN, alt_enter);
  style = static_cast<DWORD>(GetWindowLongPtrW(hwnd, GWL_STYLE));
  CHECK((style & WS_CAPTION) == 0);
  CHECK((style & WS_POPUP) == WS_POPUP);
  HMONITOR monitor = MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST);
  MONITORINFO info{};
  info.cbSize = sizeof(info);
  CHECK(GetMonitorInfoW(monitor, &info) != 0);
  RECT now{};
  CHECK(GetWindowRect(hwnd, &now) != 0);
  CHECK(SameRect(now, info.rcMonitor));

  // ... and a second Alt+Enter restores the windowed placement exactly.
  SendMessageW(hwnd, WM_SYSKEYDOWN, VK_RETURN, alt_enter);
  style = static_cast<DWORD>(GetWindowLongPtrW(hwnd, GWL_STYLE));
  CHECK((style & WS_CAPTION) == WS_CAPTION);
  RECT restored{};
  CHECK(GetWindowRect(hwnd, &restored) != 0);
  CHECK(SameRect(restored, before));

  // SetFullscreen agrees with the message path and is idempotent per state.
  window.SetFullscreen(true);
  style = static_cast<DWORD>(GetWindowLongPtrW(hwnd, GWL_STYLE));
  CHECK((style & WS_CAPTION) == 0);
  window.SetFullscreen(true);
  style = static_cast<DWORD>(GetWindowLongPtrW(hwnd, GWL_STYLE));
  CHECK((style & WS_CAPTION) == 0);
  window.SetFullscreen(false);
  style = static_cast<DWORD>(GetWindowLongPtrW(hwnd, GWL_STYLE));
  CHECK((style & WS_CAPTION) == WS_CAPTION);
  CHECK(GetWindowRect(hwnd, &restored) != 0);
  CHECK(SameRect(restored, before));

  // The window refuses to shrink below 960 x 600 logical (96 dpi here).
  MINMAXINFO mmi{};
  SendMessageW(hwnd, WM_GETMINMAXINFO, 0, reinterpret_cast<LPARAM>(&mmi));
  CHECK(mmi.ptMinTrackSize.x == 960);
  CHECK(mmi.ptMinTrackSize.y == 600);

  // Dragging to a 200% monitor sends WM_DPICHANGED (new DPI in wparam, a
  // suggested rect in lparam). The minimum size must follow the new scale:
  // keeping the creation-time factor would promise 960 x 600 logical but clamp
  // at half that on the high-DPI monitor.
  RECT suggested{};
  CHECK(GetWindowRect(hwnd, &suggested) != 0);
  SendMessageW(hwnd, WM_DPICHANGED, MAKEWPARAM(192, 192),
               reinterpret_cast<LPARAM>(&suggested));
  MINMAXINFO scaled{};
  SendMessageW(hwnd, WM_GETMINMAXINFO, 0, reinterpret_cast<LPARAM>(&scaled));
  CHECK(scaled.ptMinTrackSize.x == 1920);
  CHECK(scaled.ptMinTrackSize.y == 1200);

  // Centring lands the window at the middle of the primary work area.
  window.CenterOnScreen();
  RECT work{};
  CHECK(SystemParametersInfoW(SPI_GETWORKAREA, 0, &work, 0) != 0);
  RECT centred{};
  CHECK(GetWindowRect(hwnd, &centred) != 0);
  const int width = centred.right - centred.left;
  const int height = centred.bottom - centred.top;
  CHECK(centred.left ==
        work.left + ((work.right - work.left) - width) / 2);
  CHECK(centred.top ==
        work.top + ((work.bottom - work.top) - height) / 2);
}

}  // namespace

int main() {
  TestAppArguments();
  TestUtf8FromUtf16();
  TestWindow();

  std::printf("%d checks, %d failures\n", g_checks, g_failures);
  return g_failures == 0 ? 0 : 1;
}
