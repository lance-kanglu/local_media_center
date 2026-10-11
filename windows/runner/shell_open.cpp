#include "shell_open.h"

#include <windows.h>
#include <shellapi.h>

#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <memory>
#include <string>

namespace shell_open {
namespace {

using flutter::EncodableMap;
using flutter::EncodableValue;
using flutter::MethodCall;
using flutter::MethodChannel;
using flutter::MethodResult;
using flutter::StandardMethodCodec;

constexpr char kChannelName[] = "local_media_center/shell";

// The channel object must outlive every handler invocation; the runner lives
// for the whole process, so a function-local unique_ptr is enough.
std::unique_ptr<MethodChannel<EncodableValue>>& Channel() {
  static std::unique_ptr<MethodChannel<EncodableValue>> channel;
  return channel;
}

std::wstring Utf16FromUtf8(const std::string& utf8) {
  if (utf8.empty()) {
    return std::wstring();
  }
  const int target_length =
      ::MultiByteToWideChar(CP_UTF8, 0, utf8.c_str(),
                            static_cast<int>(utf8.size()), nullptr, 0);
  if (target_length <= 0) {
    return std::wstring();
  }
  std::wstring utf16(static_cast<size_t>(target_length), L'\0');
  ::MultiByteToWideChar(CP_UTF8, 0, utf8.c_str(),
                        static_cast<int>(utf8.size()), utf16.data(),
                        target_length);
  return utf16;
}

std::string ArgumentString(const EncodableMap& arguments, const char* key) {
  const auto it = arguments.find(EncodableValue(key));
  if (it == arguments.end()) {
    return std::string();
  }
  const auto* value = std::get_if<std::string>(&it->second);
  return value != nullptr ? *value : std::string();
}

// Hands |target| to the shell with the "open" verb: a file path goes to
// whatever program the file association names, a URI protocol (the dandanplay
// "ddplay:" link) to the handler registered for it. This runs on the platform
// thread, which is where method channel handlers are invoked and which already
// ran CoInitializeEx(COINIT_APARTMENTTHREADED) in wWinMain.
//
// Deliberately no association pre-check: an existing file whose extension has
// no default program does NOT block this call (measured on this machine,
// Windows 11: ShellExecuteExW returned true in 0.11 s), it launches the same
// OpenWith.exe prompt a double click would raise -- and that prompt is the
// system's own answer to "which program?", which is exactly what the
// system-default player is supposed to defer to.
//
// SEE_MASK_FLAG_NO_UI covers the other direction: when the shell itself would
// pop an *error* dialog, the Dart side shows a Chinese one-liner instead (see
// ShellOpen._errorMessages), which is easier to place than a system dialog
// coming out of a background app. Error codes stay ASCII so this file needs no
// encoding pragmas, mirroring folder_picker.cpp.
void HandleOpen(const MethodCall<EncodableValue>& call,
                std::unique_ptr<MethodResult<EncodableValue>> result) {
  const EncodableMap* arguments = std::get_if<EncodableMap>(call.arguments());
  if (arguments == nullptr) {
    result->Error("bad_arguments", "expected a map of arguments");
    return;
  }

  const std::wstring target = Utf16FromUtf8(ArgumentString(*arguments, "target"));
  if (target.empty()) {
    result->Error("bad_arguments", "target is empty");
    return;
  }

  SHELLEXECUTEINFOW info = {};
  info.cbSize = sizeof(info);
  info.fMask = SEE_MASK_FLAG_NO_UI;
  info.lpVerb = L"open";
  info.lpFile = target.c_str();
  info.nShow = SW_SHOWNORMAL;

  if (!::ShellExecuteExW(&info)) {
    result->Error("shell_open_failed", std::to_string(::GetLastError()));
    return;
  }
  result->Success();
}

}  // namespace

void RegisterChannel(flutter::BinaryMessenger* messenger) {
  Channel() = std::make_unique<MethodChannel<EncodableValue>>(
      messenger, kChannelName, &StandardMethodCodec::GetInstance());
  Channel()->SetMethodCallHandler(
      [](const MethodCall<EncodableValue>& call,
         std::unique_ptr<MethodResult<EncodableValue>> result) {
        HandleOpen(call, std::move(result));
      });
}

}  // namespace shell_open
