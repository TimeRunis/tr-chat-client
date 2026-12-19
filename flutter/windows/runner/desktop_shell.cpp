#include "desktop_shell.h"

#include <algorithm>

#include "resource.h"

namespace {
constexpr wchar_t kSettings[] = L"Software\\TimeRunis\\TR Chat";
constexpr wchar_t kPlacement[] = L"WindowPlacement";
constexpr wchar_t kCloseAction[] = L"CloseAction";
constexpr wchar_t kMinimizeToTray[] = L"MinimizeToTray";


DWORD Preference(const wchar_t* name) {
  DWORD value = 0;
  DWORD size = sizeof(value);
  return RegGetValueW(HKEY_CURRENT_USER, kSettings, name, RRF_RT_REG_DWORD,
                      nullptr, &value, &size) == ERROR_SUCCESS ? value : 0;
}

bool SetPreference(const wchar_t* name, DWORD value) {
  return RegSetKeyValueW(HKEY_CURRENT_USER, kSettings, name, REG_DWORD,
                         &value, sizeof(value)) == ERROR_SUCCESS;
}

// WINDOWPLACEMENT uses workspace coordinates. Keep a restored window on
// screen even after disconnecting a monitor or changing the taskbar layout.
bool FitToWorkArea(RECT& rect) {
  if (rect.right <= rect.left || rect.bottom <= rect.top) return false;
  MONITORINFO monitor{};
  monitor.cbSize = sizeof(monitor);
  if (!GetMonitorInfoW(MonitorFromRect(&rect, MONITOR_DEFAULTTONEAREST),
                       &monitor)) return false;
  const auto& area = monitor.rcWork;
  const LONG width = std::min(rect.right - rect.left, area.right - area.left);
  const LONG height = std::min(rect.bottom - rect.top, area.bottom - area.top);
  const auto& screen = monitor.rcMonitor;
  const LONG x = std::clamp(rect.left, screen.left,
                            screen.left + (area.right - area.left) - width);
  const LONG y = std::clamp(rect.top, screen.top,
                            screen.top + (area.bottom - area.top) - height);
  rect = {x, y, x + width, y + height};
  return true;
}
}  // namespace

std::string DesktopShell::CloseAction() {
  switch (Preference(kCloseAction)) {
    case 1: return "tray";
    case 2: return "quit";
    default: return "ask";
  }
}

bool DesktopShell::SetCloseAction(const std::string& action) {
  if (action == "tray") return SetPreference(kCloseAction, 1);
  if (action == "quit") return SetPreference(kCloseAction, 2);
  return action == "ask" && SetPreference(kCloseAction, 0);
}

bool DesktopShell::MinimizeToTray() {
  return Preference(kMinimizeToTray) == 1;
}

bool DesktopShell::SetMinimizeToTray(bool enabled) {
  return SetPreference(kMinimizeToTray, enabled ? 1 : 0);
}

void DesktopShell::Attach(HWND window) {
  icon_.cbSize = sizeof(icon_);
  icon_.hWnd = window;
  icon_.uID = 1;
  icon_.uFlags = NIF_MESSAGE | NIF_ICON | NIF_TIP;
  icon_.uCallbackMessage = kTrayMessage;
  original_ = icon_.hIcon = LoadIconW(GetModuleHandleW(nullptr), MAKEINTRESOURCEW(IDI_APP_ICON));
  wcscpy_s(icon_.szTip, L"TR Chat");

  WINDOWPLACEMENT placement{};
  DWORD size = sizeof(placement);
  if (RegGetValueW(HKEY_CURRENT_USER, kSettings, kPlacement, RRF_RT_REG_BINARY,
                   nullptr, &placement, &size) != ERROR_SUCCESS ||
      size != sizeof(placement) || placement.length != sizeof(placement) ||
      !FitToWorkArea(placement.rcNormalPosition)) return;
  maximize_ = placement.showCmd == SW_SHOWMAXIMIZED;
  placement.flags = 0;
  placement.showCmd = SW_HIDE;
  SetWindowPlacement(window, &placement);
}

void DesktopShell::Show() {
  ShowWindow(icon_.hWnd, maximize_ ? SW_SHOWMAXIMIZED : SW_SHOWNORMAL);
  RefreshTray();
}

void DesktopShell::SavePlacement() const {
  WINDOWPLACEMENT placement{};
  placement.length = sizeof(placement);
  if (!icon_.hWnd || !GetWindowPlacement(icon_.hWnd, &placement)) return;
  placement.showCmd = IsZoomed(icon_.hWnd) ||
      (IsIconic(icon_.hWnd) && (placement.flags & WPF_RESTORETOMAXIMIZED))
      ? SW_SHOWMAXIMIZED : SW_SHOWNORMAL;
  RegSetKeyValueW(HKEY_CURRENT_USER, kSettings, kPlacement, REG_BINARY,
                  &placement, sizeof(placement));
}

void DesktopShell::RefreshTray() {
  if (!Shell_NotifyIconW(NIM_ADD, &icon_) &&
      !Shell_NotifyIconW(NIM_MODIFY, &icon_) && !IsWindowVisible(icon_.hWnd)) {
    Activate();
  }
}

void DesktopShell::SetTooltip(const std::string& text) {
  wchar_t tip[_countof(icon_.szTip)]{};
  if (text.empty() || !MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS,
                                            text.c_str(), -1, tip, _countof(tip))) {
    wcscpy_s(tip, L"TR Chat");
  }
  if (wcscmp(tip, icon_.szTip) == 0) return;
  wcscpy_s(icon_.szTip, tip);
  Shell_NotifyIconW(NIM_MODIFY, &icon_);
}

bool DesktopShell::Hide() {
  if (!Shell_NotifyIconW(NIM_MODIFY, &icon_) &&
      !Shell_NotifyIconW(NIM_ADD, &icon_)) return false;
  SavePlacement();
  ShowWindow(icon_.hWnd, SW_HIDE);
  return true;
}

void DesktopShell::Activate() const {
  ShowWindow(icon_.hWnd, IsIconic(icon_.hWnd) ? SW_RESTORE : SW_SHOW);
  SetForegroundWindow(icon_.hWnd);
}

void DesktopShell::RequestExit() {
  exiting_ = true;
  PostMessageW(icon_.hWnd, WM_CLOSE, 0, 0);
}

void DesktopShell::TrayEvent(LPARAM event) {
  if (event == WM_LBUTTONUP || event == NIN_SELECT || event == NIN_KEYSELECT) {
    Activate();
  } else if (event == WM_RBUTTONUP || event == WM_CONTEXTMENU) {
    panel.Show();
  }
}

void DesktopShell::SetAvatar(const std::vector<uint8_t>& pixels) {
  if (!panel.flashing || pixels.size() != 32 * 32 * 4) return;
  BITMAPINFO info{};
  info.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
  info.bmiHeader.biWidth = 32;
  info.bmiHeader.biHeight = -32;
  info.bmiHeader.biPlanes = 1;
  info.bmiHeader.biBitCount = 32;
  void* bits = nullptr;
  HBITMAP bitmap = CreateDIBSection(nullptr, &info, DIB_RGB_COLORS, &bits, nullptr, 0);
  if (!bitmap) return;
  auto* dst = static_cast<uint8_t*>(bits);
  for (size_t i = 0; i < pixels.size(); i += 4) {
    dst[i] = pixels[i + 2];
    dst[i+1] = pixels[i+1];
    dst[i+2] = pixels[i];
    dst[i+3] = pixels[i+3];
  }
  BYTE mask[128]{};
  ICONINFO source{TRUE, 0, 0, CreateBitmap(32, 32, 1, 1, mask), bitmap};
  const auto next = CreateIconIndirect(&source);
  DeleteObject(source.hbmMask);
  DeleteObject(bitmap);
  if (!next) return;
  const auto old = avatar_;
  avatar_ = next;
  icon_.hIcon = original_;
  Tick();
  if (old) DestroyIcon(old);
}

void DesktopShell::Tick() {
  if (!panel.flashing || !avatar_) return;
  icon_.hIcon = icon_.hIcon == original_ ? avatar_ : original_;
  Shell_NotifyIconW(NIM_MODIFY, &icon_);
}

void DesktopShell::Flash(bool enabled) {
  if (enabled == panel.flashing) return;
  panel.flashing = enabled;
  if (enabled) {
    SetTimer(icon_.hWnd, kFlash, 550, nullptr);
  } else {
    KillTimer(icon_.hWnd, kFlash);
    icon_.hIcon = original_;
    Shell_NotifyIconW(NIM_MODIFY, &icon_);
    if (avatar_) DestroyIcon(avatar_);
    avatar_ = nullptr;
  }
  FLASHWINFO fw{sizeof(FLASHWINFO), icon_.hWnd,
      static_cast<DWORD>(enabled ? FLASHW_TRAY | FLASHW_TIMER : FLASHW_STOP), 0, 550};
  FlashWindowEx(&fw);
}

void DesktopShell::Detach() {
  if (!icon_.hWnd) return;
  panel.Close();
  Flash(false);
  Shell_NotifyIconW(NIM_DELETE, &icon_);
  icon_.hWnd = nullptr;
}
