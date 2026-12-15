#include "file_drop.h"

#include <shellapi.h>
#include <flutter/standard_method_codec.h>

#include "utils.h"

namespace {
using flutter::EncodableList;
using flutter::EncodableValue;
FORMATETC format{CF_HDROP, nullptr, DVASPECT_CONTENT, -1, TYMED_HGLOBAL};
}  // namespace

FileDrop::FileDrop(HWND view, flutter::BinaryMessenger* messenger)
    : view_(view),
      channel_(messenger, "tr_chat/file_drop",
               &flutter::StandardMethodCodec::GetInstance()) {
  channel_.SetMethodCallHandler([this](const auto& call, auto result) {
    if (call.method_name() != "bounds") {
      result->NotImplemented();
      return;
    }
    const auto* rect = std::get_if<EncodableList>(call.arguments());
    if (rect && rect->size() == 5) {
      const auto target = std::get<int32_t>(rect->at(4));
      if (target != target_) {
        DragLeave();
        target_ = target;
      }
      bounds_ = {std::get<int32_t>(rect->at(0)), std::get<int32_t>(rect->at(1)),
                 std::get<int32_t>(rect->at(2)), std::get<int32_t>(rect->at(3))};
    } else {
      SetRectEmpty(&bounds_);
      DragLeave();
    }
    result->Success();
  });
}

FileDrop::~FileDrop() {
  channel_.SetMethodCallHandler(nullptr);
}

void FileDrop::Hover(bool inside, bool original) {
  if (inside == hovering_ && (!inside || original == original_)) return;
  hovering_ = inside;
  original_ = original;
  EncodableList args{EncodableValue(target_),
                     inside ? EncodableValue(original) : EncodableValue()};
  channel_.InvokeMethod("hover", std::make_unique<EncodableValue>(args));
}

HRESULT FileDrop::DragEnter(IDataObject* data, DWORD keys, POINTL point,
                            DWORD* effect) {
  files_ = data->QueryGetData(&format) == S_OK;
  return DragOver(keys, point, effect);
}

HRESULT FileDrop::DragOver(DWORD keys, POINTL point, DWORD* effect) {
  POINT client{point.x, point.y};
  const bool inside = files_ && (*effect & DROPEFFECT_COPY) &&
                      ScreenToClient(view_, &client) && PtInRect(&bounds_, client);
  Hover(inside, (keys & MK_SHIFT) != 0);
  *effect = inside ? DROPEFFECT_COPY : DROPEFFECT_NONE;
  return S_OK;
}

HRESULT FileDrop::DragLeave() {
  files_ = false;
  Hover(false, false);
  return S_OK;
}

HRESULT FileDrop::Drop(IDataObject* data, DWORD keys, POINTL point,
                       DWORD* effect) {
  DragOver(keys, point, effect);
  const bool accepted = hovering_;
  DragLeave();
  *effect = DROPEFFECT_NONE;
  if (!accepted) return S_OK;

  STGMEDIUM medium{};
  if (FAILED(data->GetData(&format, &medium))) return S_OK;
  const auto drop = reinterpret_cast<HDROP>(medium.hGlobal);
  const UINT count = DragQueryFileW(drop, 0xFFFFFFFF, nullptr, 0);
  EncodableList paths;
  for (UINT i = 0; i < count; ++i) {
    const UINT size = DragQueryFileW(drop, i, nullptr, 0);
    std::wstring name(size + 1, L'\0');
    if (size && DragQueryFileW(drop, i, name.data(), size + 1) == size) {
      paths.emplace_back(Utf8FromUtf16(name.c_str()));
    }
  }
  ReleaseStgMedium(&medium);
  if (!paths.empty()) {
    *effect = DROPEFFECT_COPY;
    EncodableList args{EncodableValue(target_),
                       EncodableValue((keys & MK_SHIFT) != 0),
                       EncodableValue(std::move(paths))};
    channel_.InvokeMethod("drop", std::make_unique<EncodableValue>(args));
  }
  return S_OK;
}
