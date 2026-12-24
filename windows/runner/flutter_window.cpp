#include "flutter_window.h"

#include <optional>
#include <string>
#include <utility>
#include <variant>

#include "flutter/generated_plugin_registrant.h"

namespace {

std::wstring Wide(const std::string& text) {
  const int size = static_cast<int>(text.size());
  const int length =
      MultiByteToWideChar(CP_UTF8, 0, text.data(), size, nullptr, 0);
  std::wstring wide(length, L'\0');
  MultiByteToWideChar(CP_UTF8, 0, text.data(), size, wide.data(), length);
  return wide;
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
  channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(), "my_tv/window",
      &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler([this](const auto& call, auto result) {
    if (call.method_name() == "fullscreen") {
      ToggleFullscreen();
      result->Success();
    } else if (call.method_name() == "web_open") {
      OpenWeb(call.arguments(), std::move(result));
    } else if (call.method_name() == "web_close") {
      web_.Close();
      if (flutter_controller_) {
        SetFocus(flutter_controller_->view()->GetNativeWindow());
      }
      result->Success();
    } else {
      result->NotImplemented();
    }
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

void FlutterWindow::OpenWeb(
    const flutter::EncodableValue* arguments,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  std::string url, folder;
  if (const auto* given = std::get_if<flutter::EncodableMap>(arguments)) {
    for (const auto& [key, value] : *given) {
      const auto* name = std::get_if<std::string>(&key);
      const auto* text = std::get_if<std::string>(&value);
      if (!name || !text) continue;
      if (*name == "url") url = *text;
      if (*name == "folder") folder = *text;
    }
  }
  // A std::function has to be copyable, which the result alone isn't.
  std::shared_ptr<flutter::MethodResult<flutter::EncodableValue>> answer =
      std::move(result);
  web_.Open(GetHandle(), Wide(url), Wide(folder), [answer](bool opened) {
    if (opened) {
      answer->Success();
    } else {
      answer->Error("web", "WebView2 did not open");
    }
  });
}

void FlutterWindow::ToggleFullscreen() {
  HWND window = GetHandle();
  LONG_PTR style = GetWindowLongPtr(window, GWL_STYLE);
  if (!fullscreen_) {
    MONITORINFO monitor = {sizeof(MONITORINFO)};
    if (!GetWindowPlacement(window, &before_) ||
        !GetMonitorInfo(MonitorFromWindow(window, MONITOR_DEFAULTTOPRIMARY),
                        &monitor)) {
      return;
    }
    const RECT& r = monitor.rcMonitor;
    SetWindowLongPtr(window, GWL_STYLE, style & ~WS_OVERLAPPEDWINDOW);
    SetWindowPos(window, HWND_TOP, r.left, r.top, r.right - r.left,
                 r.bottom - r.top, SWP_NOOWNERZORDER | SWP_FRAMECHANGED);
  } else {
    SetWindowLongPtr(window, GWL_STYLE, style | WS_OVERLAPPEDWINDOW);
    SetWindowPlacement(window, &before_);
    SetWindowPos(window, nullptr, 0, 0, 0, 0,
                 SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOOWNERZORDER |
                     SWP_FRAMECHANGED);
  }
  fullscreen_ = !fullscreen_;
}

void FlutterWindow::OnDestroy() {
  web_.Close();
  channel_ = nullptr;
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

  const LRESULT result =
      Win32Window::MessageHandler(hwnd, message, wparam, lparam);
  if (web_.IsOpen()) {
    switch (message) {
      case WM_SIZE:
        web_.Fit();
        break;
      case WM_MOVE:
        web_.Moved();
        break;
      case WM_ACTIVATE:
        if (LOWORD(wparam) != WA_INACTIVE) web_.Focus();
        break;
    }
  }
  return result;
}
