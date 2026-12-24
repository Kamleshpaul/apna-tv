#ifndef RUNNER_WEB_PLAYER_H_
#define RUNNER_WEB_PLAYER_H_

#include <windows.h>

#include <WebView2.h>
#include <wrl/client.h>

#include <functional>
#include <memory>
#include <string>

// A page in Edge's engine (WebView2) that covers the app's window. It plays the
// copy-protected channels; see lib/services/browser_player.dart.
class WebPlayer {
 public:
  // Told once whether the page could be opened.
  using Done = std::function<void(bool opened)>;

  WebPlayer() = default;
  ~WebPlayer();
  WebPlayer(const WebPlayer&) = delete;
  WebPlayer& operator=(const WebPlayer&) = delete;

  // Shows |url| over |parent|. The engine keeps its files in |folder|.
  void Open(HWND parent, const std::wstring& url, const std::wstring& folder,
            Done done);
  void Close();
  bool IsOpen() const { return host_ != nullptr; }

  // Fills the parent again after it changed its size.
  void Fit();
  void Moved();
  void Focus();

 private:
  void CreateController(const std::wstring& url);
  void Finish(bool opened);

  HWND host_ = nullptr;
  Done done_;
  // Answers that arrive after Close() find this gone.
  std::shared_ptr<bool> alive_;
  Microsoft::WRL::ComPtr<ICoreWebView2Environment> environment_;
  Microsoft::WRL::ComPtr<ICoreWebView2Controller> controller_;
};

#endif  // RUNNER_WEB_PLAYER_H_
