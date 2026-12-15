#pragma once

#include <windows.h>
#include <oleidl.h>
#include <wrl.h>

#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>

// Only offer a copy operation inside the active Flutter chat pane.
class FileDrop final
    : public Microsoft::WRL::RuntimeClass<
          Microsoft::WRL::RuntimeClassFlags<Microsoft::WRL::ClassicCom>,
          IDropTarget> {
 public:
  FileDrop(HWND view, flutter::BinaryMessenger* messenger);
  ~FileDrop() override;
  HWND view() const { return view_; }

  HRESULT STDMETHODCALLTYPE DragEnter(IDataObject* data, DWORD keys,
                                       POINTL point, DWORD* effect) override;
  HRESULT STDMETHODCALLTYPE DragOver(DWORD keys, POINTL point,
                                      DWORD* effect) override;
  HRESULT STDMETHODCALLTYPE DragLeave() override;
  HRESULT STDMETHODCALLTYPE Drop(IDataObject* data, DWORD keys, POINTL point,
                                  DWORD* effect) override;

 private:
  HWND view_;
  flutter::MethodChannel<> channel_;
  RECT bounds_{};
  int32_t target_ = 0;
  bool files_ = false;
  bool hovering_ = false;
  bool original_ = false;
  void Hover(bool inside, bool original);
};
