#include "flutter_window.h"

#include <filesystem>
#include <fstream>
#include <optional>
#include <string>

#include <shobjidl.h>
#include <wrl/client.h>

#include "flutter/generated_plugin_registrant.h"

namespace {

using flutter::EncodableMap;
using flutter::EncodableValue;
using Microsoft::WRL::ComPtr;

std::wstring Utf8ToWide(const std::string& value) {
  if (value.empty()) {
    return {};
  }
  const int size = MultiByteToWideChar(CP_UTF8, 0, value.c_str(), -1, nullptr, 0);
  if (size <= 0) {
    return {};
  }
  std::wstring result(size, L'\0');
  MultiByteToWideChar(CP_UTF8, 0, value.c_str(), -1, result.data(), size);
  result.pop_back();
  return result;
}

const EncodableValue* FindValue(const EncodableMap& values,
                                const std::string& key) {
  const auto found = values.find(EncodableValue(key));
  return found == values.end() ? nullptr : &found->second;
}

void SaveTextFile(HWND owner,
                  const std::string& file_name,
                  const std::string& contents,
                  std::unique_ptr<flutter::MethodResult<EncodableValue>> result) {
  const std::wstring wide_file_name = Utf8ToWide(file_name);
  if (wide_file_name.empty()) {
    result->Error("invalid_file_name", "The file name is invalid");
    return;
  }

  ComPtr<IFileSaveDialog> dialog;
  HRESULT status = CoCreateInstance(CLSID_FileSaveDialog, nullptr,
                                    CLSCTX_INPROC_SERVER,
                                    IID_PPV_ARGS(dialog.GetAddressOf()));
  if (FAILED(status)) {
    result->Error("save_dialog_failed", "Could not open the save dialog");
    return;
  }

  dialog->SetTitle(L"Save exported dialogue");
  dialog->SetFileName(wide_file_name.c_str());
  std::wstring extension =
      std::filesystem::path(wide_file_name).extension().wstring();
  if (!extension.empty()) {
    extension.erase(0, 1);
    dialog->SetDefaultExtension(extension.c_str());
  }
  DWORD options = 0;
  if (SUCCEEDED(dialog->GetOptions(&options))) {
    dialog->SetOptions(options | FOS_FORCEFILESYSTEM | FOS_OVERWRITEPROMPT);
  }

  status = dialog->Show(owner);
  if (status == HRESULT_FROM_WIN32(ERROR_CANCELLED)) {
    result->Success(EncodableValue(false));
    return;
  }
  if (FAILED(status)) {
    result->Error("save_dialog_failed", "Could not open the save dialog");
    return;
  }

  ComPtr<IShellItem> selected_item;
  status = dialog->GetResult(selected_item.GetAddressOf());
  if (FAILED(status)) {
    result->Error("save_dialog_failed", "Could not read the selected file");
    return;
  }

  PWSTR selected_path = nullptr;
  status = selected_item->GetDisplayName(SIGDN_FILESYSPATH, &selected_path);
  if (FAILED(status) || selected_path == nullptr) {
    result->Error("save_dialog_failed", "The selected location is unavailable");
    return;
  }

  std::ofstream output(std::filesystem::path(selected_path), std::ios::binary);
  CoTaskMemFree(selected_path);
  if (!output) {
    result->Error("write_failed", "Could not open the selected file");
    return;
  }
  output.write(contents.data(), static_cast<std::streamsize>(contents.size()));
  output.flush();
  if (!output) {
    result->Error("write_failed", "Could not write the selected file");
    return;
  }
  result->Success(EncodableValue(true));
}

}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());

  file_export_channel_ = std::make_unique<flutter::MethodChannel<EncodableValue>>(
      flutter_controller_->engine()->messenger(),
      "dialogue_studio/file_export",
      &flutter::StandardMethodCodec::GetInstance());
  file_export_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<EncodableValue>> result) {
        if (call.method_name() != "saveTextFile") {
          result->NotImplemented();
          return;
        }

        const auto* encoded_arguments = call.arguments();
        const auto* arguments = encoded_arguments == nullptr
                                    ? nullptr
                                    : std::get_if<EncodableMap>(
                                          static_cast<const EncodableValue::super*>(
                                              encoded_arguments));
        const auto* file_name = arguments == nullptr
                                    ? nullptr
                                    : FindValue(*arguments, "fileName");
        const auto* contents = arguments == nullptr
                                   ? nullptr
                                   : FindValue(*arguments, "contents");
        if (file_name == nullptr || contents == nullptr ||
            std::get_if<std::string>(file_name) == nullptr ||
            std::get_if<std::string>(contents) == nullptr) {
          result->Error("invalid_arguments",
                        "A file name and text contents are required");
          return;
        }

        SaveTextFile(GetHandle(), *std::get_if<std::string>(file_name),
                     *std::get_if<std::string>(contents), std::move(result));
      });

  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  if (file_export_channel_) {
    file_export_channel_->SetMethodCallHandler(nullptr);
    file_export_channel_.reset();
  }
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
