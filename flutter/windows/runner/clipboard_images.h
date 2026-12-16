#pragma once

#include <windows.h>
#include <flutter/encodable_value.h>
#include <flutter/method_result.h>

void ReadClipboardImages(HWND owner, flutter::MethodResult<>& result);
