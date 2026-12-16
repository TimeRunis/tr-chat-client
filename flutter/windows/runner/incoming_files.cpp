#include "incoming_files.h"

#include <flutter/standard_method_codec.h>
#include <shlobj.h>
#include <wrl/client.h>

#include <filesystem>
#include <string>

#include "utils.h"

namespace {
using flutter::EncodableList;
using flutter::EncodableValue;
using Microsoft::WRL::ComPtr;
constexpr ULONG_PTR kFileBatch = 0x54524631;

std::wstring Executable() {
  wchar_t path[MAX_PATH];
  const DWORD size = GetModuleFileNameW(nullptr, path, MAX_PATH);
  return size && size < MAX_PATH ? std::wstring(path, size) : L"";
}

#ifndef _DEBUG
// A per-user Explorer entry. Never replace another app's shortcut.
void RegisterSendTo() {
  const auto exe = Executable();
  if (exe.empty()) return;
  PWSTR folder = nullptr;
  if (FAILED(SHGetKnownFolderPath(FOLDERID_SendTo, 0, nullptr, &folder))) return;
  const auto path = std::filesystem::path(folder) / L"TR Chat.lnk";
  CoTaskMemFree(folder);
  ComPtr<IShellLinkW> link;
  ComPtr<IPersistFile> file;
  if (FAILED(CoCreateInstance(CLSID_ShellLink, nullptr, CLSCTX_INPROC_SERVER,
                              IID_PPV_ARGS(&link))) ||
      FAILED(link.As(&file))) return;
  if (GetFileAttributesW(path.c_str()) != INVALID_FILE_ATTRIBUTES) {
    wchar_t args[MAX_PATH] = {};
    wchar_t target[MAX_PATH] = {};
    if (FAILED(file->Load(path.c_str(), STGM_READ)) ||
        FAILED(link->GetArguments(args, MAX_PATH)) ||
        wcscmp(args, L"--tr-chat-send") != 0 ||
        FAILED(link->GetPath(target, MAX_PATH, nullptr, SLGP_RAWPATH)) ||
        _wcsicmp(target, exe.c_str()) == 0) return;
  }
  if (SUCCEEDED(link->SetPath(exe.c_str())) &&
      SUCCEEDED(link->SetArguments(L"--tr-chat-send")) &&
      SUCCEEDED(link->SetWorkingDirectory(std::filesystem::path(exe).parent_path().c_str()))) {
    file->Save(path.c_str(), TRUE);
  }
}
#endif

EncodableList Files(const wchar_t* command) {
  EncodableList files;
  int count = 0;
  auto args = CommandLineToArgvW(command, &count);
  if (!args) return files;
  for (int i = 1; i < count; ++i) {
    if (std::filesystem::path(args[i]).is_absolute()) {
      files.emplace_back(Utf8FromUtf16(args[i]));
    }
  }
  LocalFree(args);
  return files;
}

BOOL CALLBACK FindRecipient(HWND hwnd, LPARAM param) {
  wchar_t class_name[80] = {};
  GetClassNameW(hwnd, class_name, 80);
  if (wcscmp(class_name, L"FLUTTER_RUNNER_WIN32_WINDOW") != 0) return TRUE;
  DWORD pid = 0;
  GetWindowThreadProcessId(hwnd, &pid);
  HANDLE process = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid);
  if (!process) return TRUE;
  wchar_t path[MAX_PATH] = {};
  DWORD size = MAX_PATH;
  const bool match = QueryFullProcessImageNameW(process, 0, path, &size) &&
                     _wcsicmp(path, Executable().c_str()) == 0;
  CloseHandle(process);
  if (!match) return TRUE;
  *reinterpret_cast<HWND*>(param) = hwnd;
  return FALSE;
}
}  // namespace

bool IncomingFiles::ForwardToRunningWindow() {
  auto command = GetCommandLineW();
  if (Files(command).empty()) return false;
  HWND hwnd = nullptr;
  EnumWindows(FindRecipient, reinterpret_cast<LPARAM>(&hwnd));
  if (!hwnd) return false;
  COPYDATASTRUCT data{kFileBatch, static_cast<DWORD>((wcslen(command) + 1) *
                                                     sizeof(wchar_t)), command};
  DWORD_PTR accepted = 0;
  if (!SendMessageTimeoutW(hwnd, WM_COPYDATA, 0, reinterpret_cast<LPARAM>(&data),
                           SMTO_ABORTIFHUNG | SMTO_BLOCK, 3000, &accepted) ||
      !accepted) return false;
  if (IsIconic(hwnd)) ShowWindow(hwnd, SW_RESTORE);
  SetForegroundWindow(hwnd);
  return true;
}

IncomingFiles::IncomingFiles(flutter::BinaryMessenger* messenger)
    : channel_(messenger, "tr_chat/incoming",
               &flutter::StandardMethodCodec::GetInstance()) {
#ifndef _DEBUG
  RegisterSendTo();
#endif
  auto files = Files(GetCommandLineW());
  if (!files.empty()) pending_.emplace_back(std::move(files));
  channel_.SetMethodCallHandler([this](const auto& call, auto result) {
    if (call.method_name() != "ready") {
      result->NotImplemented();
      return;
    }
    ready_ = true;
    result->Success(EncodableValue(pending_));
    pending_.clear();
  });
}

IncomingFiles::~IncomingFiles() {
  channel_.SetMethodCallHandler(nullptr);
}

bool IncomingFiles::Receive(const COPYDATASTRUCT* data) {
  if (!data || data->dwData != kFileBatch || !data->lpData ||
      data->cbData < sizeof(wchar_t) || data->cbData > 65536 ||
      data->cbData % sizeof(wchar_t)) return false;
  const auto command = static_cast<const wchar_t*>(data->lpData);
  if (command[data->cbData / sizeof(wchar_t) - 1] != 0) return false;
  auto files = Files(command);
  if (files.empty()) return false;
  if (ready_) {
    channel_.InvokeMethod("files", std::make_unique<EncodableValue>(std::move(files)));
  } else {
    pending_.emplace_back(std::move(files));
  }
  return true;
}
