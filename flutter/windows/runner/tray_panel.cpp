#include "tray_panel.h"
#include <windowsx.h>
#include <algorithm>

namespace {
constexpr int kIgnore = -2, kOpen = -3, kQuit = -4;
}

void TrayPanel::Show() {
  Close();
  WNDCLASSW wc{};
  wc.hInstance = GetModuleHandleW(nullptr);
  wc.lpfnWndProc = Proc;
  wc.lpszClassName = L"TRChatTrayPanel";
  wc.hCursor = LoadCursor(nullptr, IDC_ARROW);
  wc.style = CS_DROPSHADOW;
  RegisterClassW(&wc);
  POINT point{};
  GetCursorPos(&point);
  MONITORINFO monitor{sizeof(MONITORINFO)};
  GetMonitorInfoW(MonitorFromPoint(point, MONITOR_DEFAULTTONEAREST), &monitor);
  const auto& work = monitor.rcWork;
  // Use a separate tool window. Showing the inbox must not activate the chat.
  window_ = CreateWindowExW(WS_EX_TOOLWINDOW | WS_EX_TOPMOST, wc.lpszClassName,
      L"TR Chat", WS_POPUP, point.x, point.y, 1, 1, nullptr, nullptr, wc.hInstance, this);
  if (!window_) return;
  dpi_ = static_cast<int>(GetDpiForWindow(window_));
  first_ = 0;
  hover_ = -1;
  const int fit = (work.bottom - work.top - Px(120)) / Px(kRow);
  visible_ = std::clamp(Count(), 1, std::clamp(fit, 1, 6));
  const int w = Px(320), h = Px(Footer() + 54);
  const int x = std::max(work.left, std::min(point.x - w / 2, work.right - w));
  const int y = std::max(work.top, std::min(point.y - h, work.bottom - h));
  SetWindowRgn(window_, CreateRoundRectRgn(0, 0, w + 1, h + 1, Px(24), Px(24)), FALSE);
  SetWindowPos(window_, HWND_TOPMOST, x, y, w, h, SWP_SHOWWINDOW);
  Update();
  SetForegroundWindow(window_);
}

void TrayPanel::Update() {
  if (!window_) return;
  first_ = std::clamp(first_, 0, std::max(0, Count() - visible_));
  hover_ = -1;
  ClearImage();
  if (request) request(++revision_, first_, visible_, dpi_);
  InvalidateRect(window_, nullptr, FALSE);
}

void TrayPanel::ClearImage() {
  if (image_) DeleteObject(image_);
  image_ = nullptr;
}

void TrayPanel::SetPixels(int revision, const std::vector<uint8_t>& pixels) {
  if (!window_ || revision != revision_) return;
  // Flutter rounds the raster dimensions up at fractional scale factors.
  const int width = (320 * dpi_ + 95) / 96;
  const int height = ((Footer() + 54) * dpi_ + 95) / 96;
  if (pixels.size() != static_cast<size_t>(width) * height * 4) return;
  BITMAPINFO info{};
  info.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
  info.bmiHeader.biWidth = width;
  info.bmiHeader.biHeight = -height;
  info.bmiHeader.biPlanes = 1;
  info.bmiHeader.biBitCount = 32;
  void* bits = nullptr;
  auto image = CreateDIBSection(nullptr, &info, DIB_RGB_COLORS, &bits, nullptr, 0);
  if (!image) return;
  auto* dst = static_cast<uint8_t*>(bits);
  for (size_t i = 0; i < pixels.size(); i += 4) {
    dst[i] = pixels[i + 2];
    dst[i + 1] = pixels[i + 1];
    dst[i + 2] = pixels[i];
    dst[i + 3] = pixels[i + 3];
  }
  ClearImage();
  image_ = image;
  InvalidateRect(window_, nullptr, FALSE);
}

void TrayPanel::Close() {
  if (window_) DestroyWindow(window_);
}

int TrayPanel::Hit(int x, int y) const {
  if (y < Px(50)) return flashing && x >= Px(220) ? kIgnore : -1;
  if (y >= Px(Footer())) return x < Px(220) ? kOpen : kQuit;
  const int index = first_ + (y - Px(50)) / Px(kRow);
  return index < Count() ? index : -1;
}

void TrayPanel::Draw(HDC dc) {
  RECT area{};
  GetClientRect(window_, &area);
  const auto bg = CreateSolidBrush(colors[0]);
  FillRect(dc, &area, bg);
  DeleteObject(bg);
  SetBkMode(dc, TRANSPARENT);
  auto fill = [&](int x, int y, int w, int h, COLORREF color, int radius) {
    const auto brush = CreateSolidBrush(color);
    const auto old = SelectObject(dc, brush);
    const auto pen = SelectObject(dc, GetStockObject(NULL_PEN));
    RoundRect(dc, Px(x), Px(y), Px(x+w), Px(y+h), Px(radius), Px(radius));
    SelectObject(dc, old);
    SelectObject(dc, pen);
    DeleteObject(brush);
  };
  if (hover_ == kIgnore) fill(220, 8, 90, 34, colors[3], 14);
  fill(16, 48, 288, 1, colors[5], 0);
  if (hover_ >= first_ && hover_ < first_ + visible_) {
    fill(8, 52 + kRow * (hover_ - first_), 300, kRow - 4, colors[3], 16);
  }
  if (Count() > visible_) {
    const int height = std::max(15, visible_*visible_*kRow / Count());
    fill(312, 50 + (kRow*visible_-height)*first_/(Count()-visible_), 3, height, colors[2], 3);
  }
  const int y = Footer();
  fill(16, y, 288, 1, colors[5], 0);
  if (hover_ == kOpen) fill(8, y+8, 205, 38, colors[3], 14);
  if (hover_ == kQuit) fill(220, y+8, 90, 38, colors[3], 14);
  if (image_) {
    const auto source = CreateCompatibleDC(dc);
    const auto old = SelectObject(source, image_);
    const BLENDFUNCTION blend{AC_SRC_OVER, 0, 255, AC_SRC_ALPHA};
    AlphaBlend(dc, 0, 0, area.right, area.bottom, source,
               0, 0, area.right, area.bottom, blend);
    SelectObject(source, old);
    DeleteDC(source);
  }
}

LRESULT CALLBACK TrayPanel::Proc(HWND hwnd, UINT msg, WPARAM w, LPARAM l) {
  if (msg == WM_NCCREATE) {
    auto* self = static_cast<TrayPanel*>(reinterpret_cast<CREATESTRUCTW*>(l)->lpCreateParams);
    SetWindowLongPtrW(hwnd, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(self));
  }
  auto* panel = reinterpret_cast<TrayPanel*>(GetWindowLongPtrW(hwnd, GWLP_USERDATA));
  if (!panel) return DefWindowProcW(hwnd, msg, w, l);
  switch (msg) {
    case WM_NCDESTROY:
      panel->ClearImage();
      panel->window_ = nullptr;
      break;
    case WM_ACTIVATE:
      if (LOWORD(w) == WA_INACTIVE) panel->Close();
      return 0;
    case WM_KEYDOWN:
      if (w == VK_ESCAPE) panel->Close();
      return 0;
    case WM_PAINT: {
      PAINTSTRUCT paint{};
      const auto dc = BeginPaint(hwnd, &paint);
      panel->Draw(dc);
      EndPaint(hwnd, &paint);
      return 0;
    }
    case WM_MOUSEWHEEL:
      panel->first_ += GET_WHEEL_DELTA_WPARAM(w) < 0 ? 1 : -1;
      panel->Update();
      return 0;
    case WM_MOUSEMOVE:
    case WM_LBUTTONUP: {
      const int hit = panel->Hit(GET_X_LPARAM(l), GET_Y_LPARAM(l));
      if (msg == WM_MOUSEMOVE) {
        if (panel->hover_ != hit) {
          panel->hover_ = hit;
          InvalidateRect(hwnd, nullptr, FALSE);
        }
        return 0;
      }
      if (hit == -1 || !panel->action) return 0;
      const auto command = hit >= 0 ? panel->rows[hit] :
          std::string(hit == kQuit ? "quit" : hit == kIgnore ? "ignore" : "open");
      if (hit != kIgnore) panel->Close();
      panel->action(command);
      return 0;
    }
  }
  return DefWindowProcW(hwnd, msg, w, l);
}
