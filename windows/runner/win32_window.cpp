#include "win32_window.h"

#include <dwmapi.h>
#include <flutter_windows.h>

#include "resource.h"

namespace {

/// Window attribute that enables dark mode window decorations.
///
/// Redefined in case the developer's machine has a Windows SDK older than
/// version 10.0.22000.0.
/// See: https://docs.microsoft.com/windows/win32/api/dwmapi/ne-dwmapi-dwmwindowattribute
#ifndef DWMWA_USE_IMMERSIVE_DARK_MODE
#define DWMWA_USE_IMMERSIVE_DARK_MODE 20
#endif

constexpr const wchar_t kWindowClassName[] = L"FLUTTER_RUNNER_WIN32_WINDOW";

/// Minimum window size in logical pixels. Below this the poster wall cannot
/// lay out a usable number of columns, so the window refuses to shrink further.
constexpr int kMinWindowWidth = 960;
constexpr int kMinWindowHeight = 600;

// The number of Win32Window objects that currently exist.
static int g_active_window_count = 0;

using EnableNonClientDpiScaling = BOOL __stdcall(HWND hwnd);

// Scale helper to convert logical scaler values to physical using passed in
// scale factor
int Scale(int source, double scale_factor) {
  return static_cast<int>(source * scale_factor);
}

// Shrinks a requested physical window dimension so it never exceeds the
// monitor's work area. Without this a window sized for a large logical
// resolution overflows a smaller screen (common at 200% display scaling).
int ClampToWorkArea(int requested, HMONITOR monitor, bool is_width) {
  MONITORINFO info{};
  info.cbSize = sizeof(MONITORINFO);
  if (!GetMonitorInfo(monitor, &info)) {
    return requested;
  }
  const int available = is_width ? info.rcWork.right - info.rcWork.left
                                 : info.rcWork.bottom - info.rcWork.top;
  return requested > available ? available : requested;
}

// Dynamically loads the |EnableNonClientDpiScaling| from the User32 module.
// This API is only needed for PerMonitor V1 awareness mode.
void EnableFullDpiSupportIfAvailable(HWND hwnd) {
  HMODULE user32_module = LoadLibraryA("User32.dll");
  if (!user32_module) {
    return;
  }
  auto enable_non_client_dpi_scaling =
      reinterpret_cast<EnableNonClientDpiScaling*>(
          GetProcAddress(user32_module, "EnableNonClientDpiScaling"));
  if (enable_non_client_dpi_scaling != nullptr) {
    enable_non_client_dpi_scaling(hwnd);
  }
  FreeLibrary(user32_module);
}

}  // namespace

// Manages the Win32Window's window class registration.
class WindowClassRegistrar {
 public:
  ~WindowClassRegistrar() = default;

  // Returns the singleton registrar instance.
  static WindowClassRegistrar* GetInstance() {
    if (!instance_) {
      instance_ = new WindowClassRegistrar();
    }
    return instance_;
  }

  // Returns the name of the window class, registering the class if it hasn't
  // previously been registered.
  const wchar_t* GetWindowClass();

  // Unregisters the window class. Should only be called if there are no
  // instances of the window.
  void UnregisterWindowClass();

 private:
  WindowClassRegistrar() = default;

  static WindowClassRegistrar* instance_;

  bool class_registered_ = false;
};

WindowClassRegistrar* WindowClassRegistrar::instance_ = nullptr;

const wchar_t* WindowClassRegistrar::GetWindowClass() {
  if (!class_registered_) {
    WNDCLASS window_class{};
    window_class.hCursor = LoadCursor(nullptr, IDC_ARROW);
    window_class.lpszClassName = kWindowClassName;
    window_class.style = CS_HREDRAW | CS_VREDRAW;
    window_class.cbClsExtra = 0;
    window_class.cbWndExtra = 0;
    window_class.hInstance = GetModuleHandle(nullptr);
    window_class.hIcon =
        LoadIcon(window_class.hInstance, MAKEINTRESOURCE(IDI_APP_ICON));
    window_class.hbrBackground = 0;
    window_class.lpszMenuName = nullptr;
    window_class.lpfnWndProc = Win32Window::WndProc;
    RegisterClass(&window_class);
    class_registered_ = true;
  }
  return kWindowClassName;
}

void WindowClassRegistrar::UnregisterWindowClass() {
  UnregisterClass(kWindowClassName, nullptr);
  class_registered_ = false;
}

Win32Window::Win32Window() {
  ++g_active_window_count;
}

Win32Window::~Win32Window() {
  --g_active_window_count;
  Destroy();
}

bool Win32Window::Create(const std::wstring& title,
                         const Point& origin,
                         const Size& size) {
  Destroy();

  const wchar_t* window_class =
      WindowClassRegistrar::GetInstance()->GetWindowClass();

  const POINT target_point = {static_cast<LONG>(origin.x),
                              static_cast<LONG>(origin.y)};
  HMONITOR monitor = MonitorFromPoint(target_point, MONITOR_DEFAULTTONEAREST);
  UINT dpi = FlutterDesktopGetDpiForMonitor(monitor);
  double scale_factor = dpi / 96.0;
  // Remembered for WM_GETMINMAXINFO, which arrives while CreateWindow runs and
  // therefore cannot read the scale back off the window handle yet.
  scale_factor_ = scale_factor;

  HWND window = CreateWindow(
      window_class, title.c_str(), WS_OVERLAPPEDWINDOW,
      Scale(origin.x, scale_factor), Scale(origin.y, scale_factor),
      ClampToWorkArea(Scale(size.width, scale_factor), monitor,
                      /*is_width=*/true),
      ClampToWorkArea(Scale(size.height, scale_factor), monitor,
                      /*is_width=*/false),
      nullptr, nullptr, GetModuleHandle(nullptr), this);

  if (!window) {
    return false;
  }

  UpdateTheme(window);

  return OnCreate();
}

bool Win32Window::Show() {
  return ShowWindow(window_handle_, SW_SHOWNORMAL);
}

// static
LRESULT CALLBACK Win32Window::WndProc(HWND const window,
                                      UINT const message,
                                      WPARAM const wparam,
                                      LPARAM const lparam) noexcept {
  if (message == WM_NCCREATE) {
    auto window_struct = reinterpret_cast<CREATESTRUCT*>(lparam);
    SetWindowLongPtr(window, GWLP_USERDATA,
                     reinterpret_cast<LONG_PTR>(window_struct->lpCreateParams));

    auto that = static_cast<Win32Window*>(window_struct->lpCreateParams);
    EnableFullDpiSupportIfAvailable(window);
    that->window_handle_ = window;
  } else if (Win32Window* that = GetThisFromHandle(window)) {
    return that->MessageHandler(window, message, wparam, lparam);
  }

  return DefWindowProc(window, message, wparam, lparam);
}

LRESULT
Win32Window::MessageHandler(HWND hwnd,
                            UINT const message,
                            WPARAM const wparam,
                            LPARAM const lparam) noexcept {
  switch (message) {
    case WM_DESTROY:
      window_handle_ = nullptr;
      Destroy();
      if (quit_on_close_) {
        PostQuitMessage(0);
      }
      return 0;

    case WM_GETMINMAXINFO: {
      if (fullscreen_) {
        // The borderless full screen window is sized to the monitor, which can
        // be smaller than the minimum windowed size on an unusual setup.
        break;
      }
      auto* info = reinterpret_cast<MINMAXINFO*>(lparam);
      info->ptMinTrackSize.x = Scale(kMinWindowWidth, scale_factor_);
      info->ptMinTrackSize.y = Scale(kMinWindowHeight, scale_factor_);
      return 0;
    }

    case WM_SYSKEYDOWN:
      // Alt+Enter toggles full screen, the convention shared by mpv and most
      // media players. The 29th bit of lparam tells that Alt is held down.
      if (wparam == VK_RETURN && (lparam & (1 << 29)) != 0) {
        SetFullscreen(!fullscreen_);
        return 0;
      }
      break;

    case WM_DPICHANGED: {
      // The new DPI is in wparam (X in the high word, Y in the low word) and a
      // suggested window rect is in lparam. The scale factor must follow it:
      // WM_GETMINMAXINFO keeps using scale_factor_ to clamp the minimum window
      // size, and dragging the window to a monitor with another DPI used to
      // keep the factor of the monitor it was created on -- so on a 200%
      // monitor the promised 960 x 600 logical floor became 480 x 300.
      if (HIWORD(wparam) != 0) {
        scale_factor_ = static_cast<double>(HIWORD(wparam)) / 96.0;
      }

      auto newRectSize = reinterpret_cast<RECT*>(lparam);
      LONG newWidth = newRectSize->right - newRectSize->left;
      LONG newHeight = newRectSize->bottom - newRectSize->top;

      SetWindowPos(hwnd, nullptr, newRectSize->left, newRectSize->top, newWidth,
                   newHeight, SWP_NOZORDER | SWP_NOACTIVATE);

      return 0;
    }
    case WM_SIZE: {
      RECT rect = GetClientArea();
      if (child_content_ != nullptr) {
        // Size and position the child window.
        MoveWindow(child_content_, rect.left, rect.top, rect.right - rect.left,
                   rect.bottom - rect.top, TRUE);
      }
      return 0;
    }

    case WM_ACTIVATE:
      if (child_content_ != nullptr) {
        SetFocus(child_content_);
      }
      return 0;

    case WM_DWMCOLORIZATIONCOLORCHANGED:
      UpdateTheme(hwnd);
      return 0;
  }

  // Use the hwnd argument rather than the window_handle_ member: WM_DESTROY
  // clears the member, and messages still arriving while the window is being
  // torn down would otherwise call DefWindowProc with a null handle (the
  // default handling they need is then lost).
  return DefWindowProc(hwnd, message, wparam, lparam);
}

void Win32Window::Destroy() {
  OnDestroy();

  if (window_handle_) {
    DestroyWindow(window_handle_);
    window_handle_ = nullptr;
  }
  if (g_active_window_count == 0) {
    WindowClassRegistrar::GetInstance()->UnregisterWindowClass();
  }
}

Win32Window* Win32Window::GetThisFromHandle(HWND const window) noexcept {
  return reinterpret_cast<Win32Window*>(
      GetWindowLongPtr(window, GWLP_USERDATA));
}

void Win32Window::SetChildContent(HWND content) {
  child_content_ = content;
  SetParent(content, window_handle_);
  RECT frame = GetClientArea();

  MoveWindow(content, frame.left, frame.top, frame.right - frame.left,
             frame.bottom - frame.top, true);

  SetFocus(child_content_);
}

RECT Win32Window::GetClientArea() {
  RECT frame;
  GetClientRect(window_handle_, &frame);
  return frame;
}

HWND Win32Window::GetHandle() {
  return window_handle_;
}

void Win32Window::SetQuitOnClose(bool quit_on_close) {
  quit_on_close_ = quit_on_close;
}

void Win32Window::CenterOnScreen() {
  if (!window_handle_) {
    return;
  }
  RECT work_area;
  if (!SystemParametersInfo(SPI_GETWORKAREA, 0, &work_area, 0)) {
    return;
  }
  RECT rect;
  if (!GetWindowRect(window_handle_, &rect)) {
    return;
  }
  const int width = rect.right - rect.left;
  const int height = rect.bottom - rect.top;
  const int x = work_area.left + ((work_area.right - work_area.left) - width) / 2;
  const int y = work_area.top + ((work_area.bottom - work_area.top) - height) / 2;
  SetWindowPos(window_handle_, nullptr, x, y, 0, 0,
               SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE);
}

void Win32Window::SetFullscreen(bool fullscreen) {
  if (!window_handle_ || fullscreen_ == fullscreen) {
    return;
  }

  if (fullscreen) {
    windowed_style_ = GetWindowLongPtr(window_handle_, GWL_STYLE);
    windowed_placement_ = {};
    windowed_placement_.length = sizeof(WINDOWPLACEMENT);
    if (!GetWindowPlacement(window_handle_, &windowed_placement_)) {
      windowed_placement_ = {};
    }

    MONITORINFO info{};
    info.cbSize = sizeof(MONITORINFO);
    if (!GetMonitorInfo(
            MonitorFromWindow(window_handle_, MONITOR_DEFAULTTONEAREST),
            &info)) {
      return;
    }

    // Keep the window's current visibility: this also runs before the first
    // Flutter frame, and it is that frame which shows the window (see
    // FlutterWindow::OnCreate), so the window must not pop up empty here.
    const LONG_PTR visible_style = windowed_style_ & WS_VISIBLE;

    // Flipped before the style change: WM_GETMINMAXINFO arrives during
    // SetWindowPos and must not clamp the window back to the minimum size.
    fullscreen_ = true;
    SetWindowLongPtr(window_handle_, GWL_STYLE,
                     WS_POPUP | WS_CLIPCHILDREN | visible_style);
    SetWindowPos(window_handle_, HWND_TOP, info.rcMonitor.left,
                 info.rcMonitor.top, info.rcMonitor.right - info.rcMonitor.left,
                 info.rcMonitor.bottom - info.rcMonitor.top,
                 SWP_FRAMECHANGED | SWP_NOOWNERZORDER |
                     (visible_style != 0 ? SWP_SHOWWINDOW : 0U));
    return;
  }

  fullscreen_ = false;
  if (windowed_style_ != 0) {
    SetWindowLongPtr(window_handle_, GWL_STYLE, windowed_style_);
  }
  if (windowed_placement_.length != 0) {
    SetWindowPlacement(window_handle_, &windowed_placement_);
  }
  SetWindowPos(window_handle_, nullptr, 0, 0, 0, 0,
               SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOOWNERZORDER |
                   SWP_FRAMECHANGED);
}

bool Win32Window::OnCreate() {
  // No-op; provided for subclasses.
  return true;
}

void Win32Window::OnDestroy() {
  // No-op; provided for subclasses.
}

void Win32Window::UpdateTheme(HWND const window) {
  // This app is always dark, so the title bar is forced dark regardless of the
  // system app theme preference.
  BOOL enable_dark_mode = TRUE;
  DwmSetWindowAttribute(window, DWMWA_USE_IMMERSIVE_DARK_MODE,
                        &enable_dark_mode, sizeof(enable_dark_mode));
}
