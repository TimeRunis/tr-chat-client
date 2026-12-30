#include <windows.h>
#include <shellapi.h>

#include <filesystem>
#include <stdexcept>
#include <string>
#include <vector>

namespace fs = std::filesystem;

namespace {
const fs::path kProgram = L"tr_chat.exe";

bool IsLink(const fs::path& path) {
  const auto attributes = GetFileAttributesW(path.c_str());
  return attributes != INVALID_FILE_ATTRIBUTES &&
         (attributes & FILE_ATTRIBUTE_REPARSE_POINT) != 0;
}

bool Restart(const fs::path& root) {
  STARTUPINFOW startup{};
  startup.cb = sizeof(startup);
  PROCESS_INFORMATION info{};
  if (!CreateProcessW((root / kProgram).c_str(), nullptr, nullptr, nullptr,
                      FALSE, 0, nullptr, root.c_str(), &startup, &info)) {
    return false;
  }
  CloseHandle(info.hThread);
  CloseHandle(info.hProcess);
  return true;
}

// Record each successful move so a locked DLL or failed launch can be undone
// in reverse order. Never replace the whole application directory.
struct Move {
  fs::path from;
  fs::path to;
};

bool ReplaceBundle(const fs::path& stage) {
  const auto root = stage.parent_path();
  const auto package = stage / L"TR Chat";
  const auto backup = stage / L"previous";
  std::vector<Move> moves;
  std::vector<fs::path> folders;
  auto move = [&moves](const fs::path& from, const fs::path& to) {
    fs::create_directories(to.parent_path());
    moves.push_back({from, to});
    if (!MoveFileW(from.c_str(), to.c_str())) {
      moves.pop_back();
      throw std::runtime_error("Cannot move application file");
    }
  };
  try {
    if (!stage.is_absolute() || stage != stage.lexically_normal() ||
        stage.filename().wstring().rfind(L".tr-update-", 0) != 0 ||
        IsLink(stage) || IsLink(package) || !fs::is_regular_file(root / kProgram) ||
        !fs::is_regular_file(root / L"data/app.so") ||
        !fs::is_regular_file(package / kProgram) ||
        !fs::is_regular_file(package / L"data/app.so") ||
        !fs::create_directory(backup)) {
      return false;
    }
    std::vector<fs::path> files;
    for (const auto& entry : fs::recursive_directory_iterator(package)) {
      const auto path = entry.path().lexically_relative(package);
      if (IsLink(entry.path()) || IsLink(root / path) ||
          (*path.begin() != L"data" && path != kProgram &&
           path != L"native_assets.json" &&
           (path.has_parent_path() || path.extension() != L".dll"))) {
        return false;
      }
      if (entry.is_directory()) folders.push_back(entry.path());
      if (entry.is_regular_file() && path != kProgram) files.push_back(path);
    }

    // The parent has exited. Refuse the swap if another instance opened in
    // the meantime. Hide the executable first and restore it last.
    const auto exe = root / kProgram;
    HANDLE guard = CreateFileW(exe.c_str(), GENERIC_WRITE, FILE_SHARE_DELETE,
                               nullptr, OPEN_EXISTING, 0, nullptr);
    if (guard == INVALID_HANDLE_VALUE) return false;
    try {
      move(exe, backup / kProgram);
    } catch (...) {
      CloseHandle(guard);
      throw;
    }
    CloseHandle(guard);
    for (const auto& path : files) {
      if (fs::exists(root / path)) {
        if (!fs::is_regular_file(root / path)) {
          throw std::runtime_error("Unexpected directory");
        }
        move(root / path, backup / path);
      }
      move(package / path, root / path);
    }
    move(package / kProgram, exe);
    if (!Restart(root)) throw std::runtime_error("Failed to launch");
  } catch (...) {
    for (auto it = moves.rbegin(); it != moves.rend(); ++it) {
      // Leave the backup in place if even one file could not be restored.
      MoveFileW(it->to.c_str(), it->from.c_str());
    }
    return false;
  }

  // Remove only our own backups and the now-empty staging directories.
  for (auto it = folders.rbegin(); it != folders.rend(); ++it) {
    RemoveDirectoryW(it->c_str());
  }
  RemoveDirectoryW(package.c_str());
  std::error_code ec;
  fs::remove_all(backup, ec);
  RemoveDirectoryW(stage.c_str());
  return true;
}

bool WaitAndUpdate(const wchar_t* parent, const wchar_t* path) {
  const auto pid = wcstoul(parent, nullptr, 10);
  if (pid == 0) return false;
  HANDLE process = OpenProcess(SYNCHRONIZE, FALSE, pid);
  if (process) {
    const auto wait = WaitForSingleObject(process, 30000);
    CloseHandle(process);
    if (wait != WAIT_OBJECT_0) return false;
  } else if (GetLastError() != ERROR_INVALID_PARAMETER) {
    return false;
  }
  return ReplaceBundle(path);
}
}  // namespace

int WINAPI wWinMain(HINSTANCE, HINSTANCE, PWSTR, int) {
  int argc = 0;
  auto args = CommandLineToArgvW(GetCommandLineW(), &argc);
  if (!args || argc != 3) return EXIT_FAILURE;
  const bool updated = WaitAndUpdate(args[1], args[2]);
  LocalFree(args);
  if (!updated) {
    MessageBoxW(nullptr,
                L"更新未完成。请关闭其他窗口后重新尝试，或从发布页下载 ZIP 并解压到新目录。",
                L"TR Chat", MB_OK | MB_ICONWARNING);
    return EXIT_FAILURE;
  }
  return EXIT_SUCCESS;
}
