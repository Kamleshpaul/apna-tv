#include "web_player.h"

#include <atomic>
#include <utility>

namespace {

constexpr wchar_t kHostClass[] = L"APNA_TV_WEB_PLAYER";

// Turns a function into the callback object that WebView2 wants.
template <typename Interface, typename First, typename Second>
class Handler final : public Interface {
 public:
  using Run = std::function<void(First, Second)>;
  explicit Handler(Run run) : run_(std::move(run)) {}

  HRESULT STDMETHODCALLTYPE Invoke(First first, Second second) override {
    run_(first, second);
    return S_OK;
  }
  HRESULT STDMETHODCALLTYPE QueryInterface(REFIID id, void** out) override {
    if (!out) return E_POINTER;
    if (id != __uuidof(IUnknown) && id != __uuidof(Interface)) {
      *out = nullptr;
      return E_NOINTERFACE;
    }
    *out = static_cast<Interface*>(this);
    AddRef();
    return S_OK;
  }
  ULONG STDMETHODCALLTYPE AddRef() override { return ++count_; }
  ULONG STDMETHODCALLTYPE Release() override {
    const ULONG left = --count_;
    if (left == 0) delete this;
    return left;
  }

 private:
  ~Handler() = default;
  std::atomic<ULONG> count_{0};
  Run run_;
};

using EnvironmentHandler =
    Handler<ICoreWebView2CreateCoreWebView2EnvironmentCompletedHandler, HRESULT,
            ICoreWebView2Environment*>;
using ControllerHandler =
    Handler<ICoreWebView2CreateCoreWebView2ControllerCompletedHandler, HRESULT,
            ICoreWebView2Controller*>;

HWND CreateHost(HWND parent) {
  static const bool registered = [] {
    WNDCLASSW type = {};
    type.lpfnWndProc = DefWindowProcW;
    type.hInstance = GetModuleHandleW(nullptr);
    type.hCursor = LoadCursor(nullptr, IDC_ARROW);
    type.hbrBackground = static_cast<HBRUSH>(GetStockObject(BLACK_BRUSH));
    type.lpszClassName = kHostClass;
    return RegisterClassW(&type) != 0;
  }();
  if (!registered) return nullptr;
  RECT area = {};
  GetClientRect(parent, &area);
  HWND host = CreateWindowExW(
      0, kHostClass, L"", WS_CHILD | WS_VISIBLE | WS_CLIPCHILDREN | WS_CLIPSIBLINGS,
      0, 0, area.right, area.bottom, parent, nullptr, GetModuleHandleW(nullptr),
      nullptr);
  // Above Flutter's view, which is another child of the same window.
  if (host) SetWindowPos(host, HWND_TOP, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE);
  return host;
}

}  // namespace

WebPlayer::~WebPlayer() { Close(); }

void WebPlayer::Open(HWND parent, const std::wstring& url,
                     const std::wstring& folder, Done done) {
  Close();
  done_ = std::move(done);
  host_ = CreateHost(parent);
  if (!host_) return Finish(false);
  alive_ = std::make_shared<bool>(true);
  if (environment_) return CreateController(url);

  // Playing with sound must not wait for a click.
  SetEnvironmentVariableW(L"WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS",
                          L"--autoplay-policy=no-user-gesture-required");
  std::weak_ptr<bool> alive = alive_;
  const HRESULT started = CreateCoreWebView2EnvironmentWithOptions(
      nullptr, folder.c_str(), nullptr,
      new EnvironmentHandler([this, alive, url](
                                 HRESULT result,
                                 ICoreWebView2Environment* environment) {
        if (alive.expired()) return;
        if (FAILED(result) || !environment) return Finish(false);
        environment_ = environment;
        CreateController(url);
      }));
  // Fails at once on a computer without WebView2.
  if (FAILED(started)) Finish(false);
}

void WebPlayer::CreateController(const std::wstring& url) {
  std::weak_ptr<bool> alive = alive_;
  const HRESULT started = environment_->CreateCoreWebView2Controller(
      host_, new ControllerHandler([this, alive, url](
                                       HRESULT result,
                                       ICoreWebView2Controller* controller) {
        if (alive.expired()) {
          if (controller) controller->Close();
          return;
        }
        Microsoft::WRL::ComPtr<ICoreWebView2> page;
        if (FAILED(result) || !controller ||
            FAILED(controller->get_CoreWebView2(&page)) || !page) {
          environment_ = nullptr;
          return Finish(false);
        }
        controller_ = controller;
        Microsoft::WRL::ComPtr<ICoreWebView2Controller2> colored;
        if (SUCCEEDED(controller_.As(&colored))) {
          colored->put_DefaultBackgroundColor(COREWEBVIEW2_COLOR{255, 0, 0, 0});
        }
        Microsoft::WRL::ComPtr<ICoreWebView2Settings> settings;
        if (SUCCEEDED(page->get_Settings(&settings)) && settings) {
          settings->put_AreDefaultContextMenusEnabled(FALSE);
          settings->put_AreDevToolsEnabled(FALSE);
          settings->put_IsStatusBarEnabled(FALSE);
          settings->put_IsZoomControlEnabled(FALSE);
        }
        Fit();
        const bool opened = SUCCEEDED(page->Navigate(url.c_str()));
        if (opened) Focus();
        Finish(opened);
      }));
  if (FAILED(started)) {
    environment_ = nullptr;
    Finish(false);
  }
}

void WebPlayer::Finish(bool opened) {
  Done done = std::move(done_);
  done_ = nullptr;
  if (!opened) Close();
  if (done) done(opened);
}

void WebPlayer::Close() {
  alive_ = nullptr;
  if (controller_) {
    controller_->Close();
    controller_ = nullptr;
  }
  if (host_) {
    DestroyWindow(host_);
    host_ = nullptr;
  }
  if (Done done = std::move(done_)) {
    done_ = nullptr;
    done(false);
  }
}

void WebPlayer::Fit() {
  if (!host_) return;
  RECT area = {};
  GetClientRect(GetParent(host_), &area);
  SetWindowPos(host_, HWND_TOP, 0, 0, area.right, area.bottom, SWP_NOACTIVATE);
  if (controller_) controller_->put_Bounds(area);
}

void WebPlayer::Moved() {
  if (controller_) controller_->NotifyParentWindowPositionChanged();
}

void WebPlayer::Focus() {
  if (controller_) {
    controller_->MoveFocus(COREWEBVIEW2_MOVE_FOCUS_REASON_PROGRAMMATIC);
  }
}
