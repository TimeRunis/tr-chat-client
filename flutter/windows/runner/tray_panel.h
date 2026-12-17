#pragma once
#include <windows.h>
#include <array>
#include <cstdint>
#include <functional>
#include <string>
#include <vector>

class TrayPanel {
 public:
  std::function<void(int, int, int, int)> request;
  void SetPixels(int revision, const std::vector<uint8_t>& pixels);
  std::function<void(const std::string&)> action;
  std::array<COLORREF, 7> colors{0xf7f7f7, 0x202020, 0x686868, 0xe9e9e9,
                                 0x202020, 0xdddddd, 0x4040cc};
  std::vector<std::string> rows;
  bool flashing = false;
  void Show();
  void Update();
  void Close();

 private:
  static constexpr int kRow = 72;
  HBITMAP image_ = nullptr;
  int revision_ = 0;
  void ClearImage();
  HWND window_ = nullptr;
  int hover_ = -1, first_ = 0, visible_ = 0, dpi_ = 96;
  int Px(int size) const { return MulDiv(size, dpi_, 96); }
  int Footer() const { return 50 + kRow * visible_; }
  int Count() const { return static_cast<int>(rows.size()); }
  int Hit(int x, int y) const;
  void Draw(HDC dc);
  static LRESULT CALLBACK Proc(HWND, UINT, WPARAM, LPARAM);
};
