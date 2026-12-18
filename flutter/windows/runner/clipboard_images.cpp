#include "clipboard_images.h"

#include <shellapi.h>
#include <cstring>
#include <vector>

#include "utils.h"

namespace {
using flutter::EncodableValue;
constexpr size_t kMaxBytes = 128 * 1024 * 1024;

std::vector<uint8_t> ReadPng(UINT format) {
  const auto data = GetClipboardData(format);
  const auto size = GlobalSize(data);
  if (!size || size > kMaxBytes) return {};
  const auto* bytes = static_cast<const uint8_t*>(GlobalLock(data));
  if (!bytes) return {};
  std::vector<uint8_t> png(bytes, bytes + size);
  GlobalUnlock(data);
  return png;
}

// Windows also synthesizes CF_BITMAP for DIB and DIBV5 clipboard sources.
// Ask GDI for a normalized BMP instead of interpreting arbitrary DIB layouts.
std::vector<uint8_t> ReadBitmap() {
  const auto bitmap = static_cast<HBITMAP>(GetClipboardData(CF_BITMAP));
  BITMAP source{};
  if (!bitmap || !GetObjectW(bitmap, sizeof(source), &source) ||
      source.bmWidth <= 0 || source.bmHeight <= 0) return {};
  const auto bytes = static_cast<uint64_t>(source.bmWidth) * source.bmHeight * 4;
  if (bytes > kMaxBytes) return {};
  BITMAPINFO info{};
  auto& header = info.bmiHeader;
  header.biSize = sizeof(header);
  header.biWidth = source.bmWidth;
  header.biHeight = source.bmHeight;
  header.biPlanes = 1;
  header.biBitCount = 32;
  header.biCompression = BI_RGB;
  header.biSizeImage = static_cast<DWORD>(bytes);
  BITMAPFILEHEADER file{};
  file.bfType = 0x4d42;
  file.bfOffBits = sizeof(file) + sizeof(header);
  file.bfSize = file.bfOffBits + header.biSizeImage;
  std::vector<uint8_t> bmp(file.bfSize);
  const HDC dc = GetDC(nullptr);
  if (!dc) return {};
  const int rows = GetDIBits(dc, bitmap, 0, source.bmHeight,
                             bmp.data() + file.bfOffBits, &info, DIB_RGB_COLORS);
  ReleaseDC(nullptr, dc);
  if (rows != source.bmHeight) return {};
  std::memcpy(bmp.data(), &file, sizeof(file));
  std::memcpy(bmp.data() + sizeof(file), &header, sizeof(header));
  return bmp;
}
HGLOBAL MakeBitmap(const flutter::EncodableList& args) {
  if (args.size() < 4) return nullptr;
  const int width = std::get<int>(args[1]);
  const int height = std::get<int>(args[2]);
  const auto& rgba = std::get<std::vector<uint8_t>>(args[3]);
  if (width <= 0 || height <= 0 || rgba.size() > kMaxBytes ||
      static_cast<uint64_t>(width) * height * 4 != rgba.size()) return nullptr;
  BITMAPV5HEADER header{};
  header.bV5Size = sizeof(header);
  header.bV5Width = width;
  header.bV5Height = -height;  // Flutter's first scanline is at the top.
  header.bV5Planes = 1;
  header.bV5BitCount = 32;
  header.bV5Compression = BI_BITFIELDS;
  header.bV5SizeImage = static_cast<DWORD>(rgba.size());
  header.bV5RedMask = 0x00ff0000;
  header.bV5GreenMask = 0x0000ff00;
  header.bV5BlueMask = 0x000000ff;
  header.bV5AlphaMask = 0xff000000;
  header.bV5CSType = LCS_sRGB;
  header.bV5Intent = LCS_GM_IMAGES;
  HGLOBAL block = GlobalAlloc(GMEM_MOVEABLE, sizeof(header) + rgba.size());
  auto* dest = block ? static_cast<uint8_t*>(GlobalLock(block)) : nullptr;
  if (!dest) {
    if (block) GlobalFree(block);
    return nullptr;
  }
  std::memcpy(dest, &header, sizeof(header));
  dest += sizeof(header);
  for (size_t i = 0; i < rgba.size(); i += 4) {
    dest[i] = rgba[i + 2];
    dest[i + 1] = rgba[i + 1];
    dest[i + 2] = rgba[i];
    dest[i + 3] = rgba[i + 3];
  }
  GlobalUnlock(block);
  return block;
}
}  // namespace

void WriteClipboardImage(HWND owner, const flutter::EncodableList& args,
                         flutter::MethodResult<>& result) {
  static const UINT png = RegisterClipboardFormatW(L"PNG");
  const auto& bytes = std::get<std::vector<uint8_t>>(args.at(0));
  HGLOBAL data = GlobalAlloc(GMEM_MOVEABLE, bytes.size());
  auto* dest = data ? GlobalLock(data) : nullptr;
  if (!dest || !png) {
    if (dest) GlobalUnlock(data);
    if (data) GlobalFree(data);
    result.Error("image", "Cannot prepare clipboard image");
    return;
  }
  std::memcpy(dest, bytes.data(), bytes.size());
  GlobalUnlock(data);
  HGLOBAL dib = MakeBitmap(args);
  bool copied = false;
  if (OpenClipboard(owner)) {
    if (EmptyClipboard()) {
      // Successful calls transfer block ownership to Windows.
      if (SetClipboardData(png, data)) {
        data = nullptr;
        copied = true;
      }
      if (dib && SetClipboardData(CF_DIBV5, dib)) {
        dib = nullptr;
        copied = true;
      }
    }
    CloseClipboard();
  }
  if (data) GlobalFree(data);
  if (dib) GlobalFree(dib);
  if (copied) result.Success();
  else result.Error("busy", "Cannot write to clipboard");
}

void ReadClipboardImages(HWND owner, flutter::MethodResult<>& result) {
  static const UINT png = RegisterClipboardFormatW(L"PNG");
  static const UINT mime = RegisterClipboardFormatW(L"image/png");
  if (!OpenClipboard(owner)) {
    result.Error("busy", "Clipboard unavailable");
    return;
  }
  EncodableValue value;
  bool failed = false;
  if (IsClipboardFormatAvailable(CF_HDROP)) {
    const auto files = static_cast<HDROP>(GetClipboardData(CF_HDROP));
    flutter::EncodableList paths;
    if (files) {
      for (const auto& path : FileDropPaths(files)) paths.emplace_back(path);
    }
    failed = paths.empty();
    value = EncodableValue(std::move(paths));
  } else if (!IsClipboardFormatAvailable(CF_UNICODETEXT)) {
    // A copied text selection (e.g. spreadsheet cells) may also offer an image.
    std::vector<uint8_t> bytes;
    const bool has_png = IsClipboardFormatAvailable(png) != FALSE;
    const bool has_mime = IsClipboardFormatAvailable(mime) != FALSE;
    const bool has_bitmap = IsClipboardFormatAvailable(CF_BITMAP) != FALSE;
    if (has_png) bytes = ReadPng(png);
    if (bytes.empty() && has_mime) bytes = ReadPng(mime);
    if (bytes.empty() && has_bitmap) bytes = ReadBitmap();
    failed = (has_png || has_mime || has_bitmap) && bytes.empty();
    if (!bytes.empty()) value = EncodableValue(std::move(bytes));
  }
  CloseClipboard();
  if (failed) {
    result.Error("image", "Unable to read clipboard image");
  } else {
    result.Success(value);
  }
}
