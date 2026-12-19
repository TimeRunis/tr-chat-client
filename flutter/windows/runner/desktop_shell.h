#pragma once

#include <windows.h>
#include <shellapi.h>
#include <string>
#include "tray_panel.h"

class DesktopShell {
 public:
  static constexpr UINT kTrayMessage = WM_APP + 41;
  const UINT taskbar_created = RegisterWindowMessageW(L"TaskbarCreated");

  void Attach(HWND window);
  void Show();
  void SavePlacement() const;
  static std::string CloseAction();
  static bool SetCloseAction(const std::string& action);
  static bool MinimizeToTray();
  static bool SetMinimizeToTray(bool enabled);
  bool Hide();
  void Activate() const;
  void RequestExit();
  bool exiting() const { return exiting_; }
  TrayPanel panel;
  static constexpr UINT_PTR kFlash = 0x5443;
  void Flash(bool enabled);
  void Tick();
  void SetAvatar(const std::vector<uint8_t>& pixels);
  void SetTooltip(const std::string& text);
  void TrayEvent(LPARAM event);
  void RefreshTray();
  void Detach();

 private:
  HICON original_ = nullptr, avatar_ = nullptr;
  NOTIFYICONDATAW icon_{};
  bool maximize_ = false;
  bool exiting_ = false;
};
