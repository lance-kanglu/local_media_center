#include "folder_picker.h"

#include <windows.h>
#include <shobjidl.h>

#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <memory>
#include <string>

namespace folder_picker {
namespace {

using flutter::EncodableMap;
using flutter::EncodableValue;
using flutter::MethodCall;
using flutter::MethodChannel;
using flutter::MethodResult;
using flutter::StandardMethodCodec;

constexpr char kChannelName[] = "local_media_center/picker";

// The channel object must outlive every handler invocation; the runner lives
// for the whole process, so a function-local unique_ptr is enough.
std::unique_ptr<MethodChannel<EncodableValue>>& Channel() {
  static std::unique_ptr<MethodChannel<EncodableValue>> channel;
  return channel;
}

std::string Utf8FromUtf16(const wchar_t* utf16) {
  if (utf16 == nullptr) {
    return std::string();
  }
  const int target_length = ::WideCharToMultiByte(
      CP_UTF8, WC_ERR_INVALID_CHARS, utf16, -1, nullptr, 0, nullptr, nullptr);
  if (target_length <= 0) {
    return std::string();
  }
  std::string utf8(static_cast<size_t>(target_length) - 1, '\0');
  ::WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, utf16, -1, utf8.data(),
                        target_length, nullptr, nullptr);
  return utf8;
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

// Shows the Vista-style IFileOpenDialog. Returns the picked path as UTF-8; an
// empty string means the user cancelled. On failure |error| receives a stable
// code that the Dart side maps to a localized message. Error strings stay
// ASCII so this file needs no encoding pragmas, mirroring main.cpp.
std::string RunFileOpenDialog(bool folders, const std::wstring& title,
                              const std::wstring& initial,
                              const std::wstring& filter_name,
                              const std::wstring& filter_spec,
                              std::string* error) {
  IFileOpenDialog* dialog = nullptr;
  HRESULT hr = ::CoCreateInstance(CLSID_FileOpenDialog, nullptr,
                                  CLSCTX_INPROC_SERVER, IID_IFileOpenDialog,
                                  reinterpret_cast<void**>(&dialog));
  if (FAILED(hr)) {
    *error = "dialog_create_failed";
    return std::string();
  }

  // The dialog runs modally on this (platform) thread; the runner already
  // called CoInitializeEx(COINIT_APARTMENTTHREADED) in wWinMain.
  DWORD options = FOS_FORCEFILESYSTEM | FOS_PATHMUSTEXIST;
  options |= folders ? FOS_PICKFOLDERS : FOS_FILEMUSTEXIST;
  dialog->SetOptions(options);

  if (!title.empty()) {
    dialog->SetTitle(title.c_str());
  }

  if (!initial.empty()) {
    IShellItem* start = nullptr;
    hr = ::SHCreateItemFromParsingName(initial.c_str(), nullptr,
                                       IID_PPV_ARGS(&start));
    if (SUCCEEDED(hr) && start != nullptr) {
      dialog->SetFolder(start);
      start->Release();
    }
    // A stale initial directory must not break the dialog; fall through and
    // let it open at the default location instead.
  }

  if (!folders && !filter_spec.empty()) {
    const COMDLG_FILTERSPEC filters[] = {
        {filter_name.empty() ? L"Files" : filter_name.c_str(),
         filter_spec.c_str()},
    };
    dialog->SetFileTypes(1, filters);
    dialog->SetFileTypeIndex(1);
  }

  std::string picked;
  hr = dialog->Show(::GetForegroundWindow());
  if (SUCCEEDED(hr)) {
    IShellItem* item = nullptr;
    if (SUCCEEDED(dialog->GetResult(&item)) && item != nullptr) {
      PWSTR path = nullptr;
      if (SUCCEEDED(item->GetDisplayName(SIGDN_FILESYSPATH, &path))) {
        picked = Utf8FromUtf16(path);
        ::CoTaskMemFree(path);
      }
      item->Release();
    }
  } else if (hr != HRESULT_FROM_WIN32(ERROR_CANCELLED)) {
    *error = "dialog_show_failed";
  }
  dialog->Release();
  return picked;
}

void HandlePick(const MethodCall<EncodableValue>& call,
                std::unique_ptr<MethodResult<EncodableValue>> result) {
  const EncodableMap* arguments = std::get_if<EncodableMap>(call.arguments());
  if (arguments == nullptr) {
    result->Error("bad_arguments", "expected a map of arguments");
    return;
  }

  const bool folders = call.method_name() == "pickFolder";
  std::string error;
  const std::string picked = RunFileOpenDialog(
      folders, Utf16FromUtf8(ArgumentString(*arguments, "title")),
      Utf16FromUtf8(ArgumentString(*arguments, "initialDirectory")),
      Utf16FromUtf8(ArgumentString(*arguments, "filterName")),
      Utf16FromUtf8(ArgumentString(*arguments, "filterSpec")), &error);

  if (!error.empty()) {
    result->Error(error, "the system file dialog failed");
  } else if (picked.empty()) {
    result->Success();
  } else {
    result->Success(EncodableValue(picked));
  }
}

}  // namespace

void RegisterChannel(flutter::BinaryMessenger* messenger) {
  Channel() = std::make_unique<MethodChannel<EncodableValue>>(
      messenger, kChannelName, &StandardMethodCodec::GetInstance());
  Channel()->SetMethodCallHandler(
      [](const MethodCall<EncodableValue>& call,
         std::unique_ptr<MethodResult<EncodableValue>> result) {
        HandlePick(call, std::move(result));
      });
}

}  // namespace folder_picker
