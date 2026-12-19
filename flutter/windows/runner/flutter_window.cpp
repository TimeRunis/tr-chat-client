#include "flutter_window.h"
#include "clipboard_images.h"

#include <optional>
#include <flutter/standard_method_codec.h>

#include "flutter/generated_plugin_registrant.h"

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  shell_.Attach(GetHandle());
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
  incoming_ = std::make_unique<IncomingFiles>(
      flutter_controller_->engine()->messenger());
  window_channel_ = std::make_unique<flutter::MethodChannel<>>(
      flutter_controller_->engine()->messenger(), "tr_chat/window",
      &flutter::StandardMethodCodec::GetInstance());
  shell_.panel.request = [this](int revision, int first, int count, int dpi) {
    using flutter::EncodableValue;
    window_channel_->InvokeMethod("trayRender",
        std::make_unique<EncodableValue>(flutter::EncodableList{
            EncodableValue(revision), EncodableValue(first),
            EncodableValue(count), EncodableValue(dpi)}));
  };
  shell_.panel.action = [this](const std::string& command) {
    if (command == "quit") {
      shell_.RequestExit();
    } else if (command == "ignore") {
      shell_.Flash(false);
      shell_.panel.Update();
      window_channel_->InvokeMethod("trayIgnore", nullptr);
    } else {
      if (command != "open") {
        window_channel_->InvokeMethod("trayOpen",
            std::make_unique<flutter::EncodableValue>(command));
      }
      shell_.Activate();
    }
  };
  window_channel_->SetMethodCallHandler([this](const auto& call, auto result) {
    const HWND hwnd = GetHandle();
    const auto& method = call.method_name();
    if (method == "trayAvatar") {
      shell_.SetAvatar(std::get<std::vector<uint8_t>>(*call.arguments()));
      result->Success();
      return;
    }
    if (method == "trayPixels") {
      const auto& args = std::get<flutter::EncodableList>(*call.arguments());
      shell_.panel.SetPixels(std::get<int32_t>(args[0]),
                             std::get<std::vector<uint8_t>>(args[1]));
      result->Success();
      return;
    }
    if (method == "trayUpdate") {
      using flutter::EncodableList;
      const auto& args = std::get<EncodableList>(*call.arguments());
      const auto& palette = std::get<EncodableList>(args[0]);
      auto& panel = shell_.panel;
      for (size_t i = 0; i < palette.size() && i < panel.colors.size(); ++i) {
        const auto color = std::get<int32_t>(palette[i]);
        panel.colors[i] = RGB((color >> 16) & 255, (color >> 8) & 255, color & 255);
      }
      panel.rows.clear();
      for (const auto& entry : std::get<EncodableList>(args[1])) {
        panel.rows.push_back(std::get<std::string>(entry));
      }
      shell_.Flash(std::get<bool>(args[2]));
      shell_.SetTooltip(args.size() > 3 ? std::get<std::string>(args[3]) : "TR Chat");
      panel.Update();
      result->Success();
      return;
    }
    if (method == "focused") {
      result->Success(flutter::EncodableValue(
          GetForegroundWindow() == hwnd && IsWindowVisible(hwnd) && !IsIconic(hwnd)));
      return;
    }
    if (method == "clipboardImages") {
      ReadClipboardImages(hwnd, *result);
      return;
    }
    if (method == "copyImage") {
      WriteClipboardImage(hwnd, std::get<flutter::EncodableList>(*call.arguments()), *result);
      return;
    }
    if (method == "windowPreferences") {
      using flutter::EncodableValue;
      result->Success(EncodableValue(flutter::EncodableMap{
          {EncodableValue("close"), EncodableValue(DesktopShell::CloseAction())},
          {EncodableValue("minimizeToTray"), EncodableValue(DesktopShell::MinimizeToTray())},
      }));
      return;
    }
    if (method == "setCloseAction" || method == "setMinimizeToTray") {
      const auto* action = std::get_if<std::string>(call.arguments());
      const auto* minimize = std::get_if<bool>(call.arguments());
      const bool saved = method == "setCloseAction"
          ? action && DesktopShell::SetCloseAction(*action)
          : minimize && DesktopShell::SetMinimizeToTray(*minimize);
      if (saved) {
        result->Success();
      } else {
        result->Error("settings", "Unable to save window preferences");
      }
      return;
    }
    if (method == "maximized") {
      result->Success(flutter::EncodableValue(IsZoomed(hwnd) != FALSE));
      return;
    }
    if (method == "activate") {
      shell_.Activate();
    } else if (method == "hide") {
      result->Success(flutter::EncodableValue(shell_.Hide()));
      return;
    } else if (method == "quit") {
      shell_.RequestExit();
    } else if (method == "minimize") {
      PostMessage(hwnd, WM_SYSCOMMAND, SC_MINIMIZE, 0);
    } else if (method == "toggle") {
      PostMessage(hwnd, WM_SYSCOMMAND, IsZoomed(hwnd) ? SC_RESTORE : SC_MAXIMIZE, 0);
    } else if (method == "close") {
      PostMessage(hwnd, WM_CLOSE, 0, 0);
    } else {
      result->NotImplemented();
      return;
    }
    result->Success();
  });
  SetChildContent(flutter_controller_->view()->GetNativeWindow());
  file_drop_ = Microsoft::WRL::Make<FileDrop>(
      flutter_controller_->view()->GetNativeWindow(),
      flutter_controller_->engine()->messenger());
  if (FAILED(RegisterDragDrop(file_drop_->view(), file_drop_.Get()))) {
    file_drop_.Reset();
  }

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    shell_.Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  shell_.Detach();
  incoming_.reset();
  if (file_drop_) {
    RevokeDragDrop(file_drop_->view());
    file_drop_.Reset();
  }
  if (window_channel_) {
    window_channel_->SetMethodCallHandler(nullptr);
    window_channel_.reset();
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
  if (window_channel_ && (message == WM_ACTIVATE || message == WM_SHOWWINDOW ||
                          message == WM_SIZE)) {
    const bool focused = message == WM_ACTIVATE
        ? LOWORD(wparam) != WA_INACTIVE && HIWORD(wparam) == 0
        : GetForegroundWindow() == hwnd &&
              (message == WM_SHOWWINDOW ? wparam != 0 : wparam != SIZE_MINIMIZED && IsWindowVisible(hwnd));
    if (focused_ != focused) {
      focused_ = focused;
      window_channel_->InvokeMethod("focused",
          std::make_unique<flutter::EncodableValue>(focused));
    }
  }
  // Handle the caption button, system menu and taskbar alike. Fall back to
  // normal minimization if the tray icon could not be restored.
  if (message == WM_SYSCOMMAND && (wparam & 0xfff0) == SC_MINIMIZE &&
      DesktopShell::MinimizeToTray() && shell_.Hide()) {
    return 0;
  }
  if (message == WM_SIZE && wparam == SIZE_MINIMIZED && IsWindowVisible(hwnd) &&
      DesktopShell::MinimizeToTray()) {
    shell_.Hide();
  }
  if (message == WM_CLOSE && window_channel_ && !shell_.exiting()) {
    shell_.Activate();
    window_channel_->InvokeMethod("requestClose", nullptr);
    return 0;
  }
  if (message == WM_EXITSIZEMOVE || message == WM_CLOSE ||
      message == WM_QUERYENDSESSION) {
    shell_.SavePlacement();
  }
  if (message == WM_TIMER && wparam == DesktopShell::kFlash) {
    shell_.Tick();
    return 0;
  }
  if (message == DesktopShell::kTrayMessage) {
    shell_.TrayEvent(lparam);
    return 0;
  }
  if (shell_.taskbar_created && message == shell_.taskbar_created && window_channel_) {
    shell_.RefreshTray();
    return 0;
  }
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
    case WM_COPYDATA:
      if (!incoming_ || !incoming_->Receive(
          reinterpret_cast<const COPYDATASTRUCT*>(lparam))) return FALSE;
      shell_.Activate();
      return TRUE;
    case WM_SIZE:
      if (window_channel_ && wparam != SIZE_MINIMIZED &&
          maximized_ != (wparam == SIZE_MAXIMIZED)) {
        maximized_ = wparam == SIZE_MAXIMIZED;
        window_channel_->InvokeMethod("maximized",
            std::make_unique<flutter::EncodableValue>(maximized_));
      }
      break;
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
