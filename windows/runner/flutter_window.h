#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>

#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <memory>

#include "web_player.h"
#include "win32_window.h"

// A window that does nothing but host a Flutter view.
class FlutterWindow : public Win32Window {
 public:
  // Creates a new FlutterWindow hosting a Flutter view running |project|.
  explicit FlutterWindow(const flutter::DartProject& project);
  virtual ~FlutterWindow();

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  // Covers the whole screen, or goes back to the window from before.
  void ToggleFullscreen();

  // Shows the page that plays copy-protected channels over the Flutter view.
  void OpenWeb(const flutter::EncodableValue* arguments,
               std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);

  WebPlayer web_;
  bool fullscreen_ = false;
  WINDOWPLACEMENT before_ = {sizeof(WINDOWPLACEMENT)};
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;

  // The project to run.
  flutter::DartProject project_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
