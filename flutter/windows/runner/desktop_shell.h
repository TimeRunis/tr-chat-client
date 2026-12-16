#pragma once

#include <windows.h>
#include <shellapi.h>

class DesktopShell {
 public:
  static constexpr UINT kTrayMessage = WM_APP + 41;
  const UINT taskbar_created = RegisterWindowMessageW(L"TaskbarCreated");

  void Attach(HWND window);
  void Show();
  void SavePlacement() const;
  bool Hide();
  void Activate() const;
  void RequestExit();
  bool exiting() const { return exiting_; }
  void TrayEvent(LPARAM event);
  void RefreshTray();
  void Detach();

 private:
  NOTIFYICONDATAW icon_{};
  bool maximize_ = false;
  bool exiting_ = false;
};
