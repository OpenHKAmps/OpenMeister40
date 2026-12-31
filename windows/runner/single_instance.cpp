#include "single_instance.h"

#include <sddl.h>
#include <shellapi.h>

#include <algorithm>
#include <memory>

#include "document_policy.h"
#include "document_product.h"

namespace {
#if OPENMEISTER_DOCUMENT_PRODUCT == 40
constexpr wchar_t kProduct[] = L"org.openhkamp.openmeister40";
#elif OPENMEISTER_DOCUMENT_PRODUCT == 36
constexpr wchar_t kProduct[] = L"org.openhkamp.openmeister36";
#else
constexpr wchar_t kProduct[] = L"org.openhkamp.openwmi";
#endif

struct Close {
  void operator()(HANDLE handle) const { CloseHandle(handle); }
};
using Handle = std::unique_ptr<void, Close>;

// Local\ scopes the gate to this interactive session. Include the token SID
// so "Run as different user" in that session has an independent library.
std::wstring UserSid(HANDLE process) {
  HANDLE raw = nullptr;
  if (!OpenProcessToken(process, TOKEN_QUERY, &raw)) return {};
  Handle token(raw);
  alignas(TOKEN_USER) BYTE info[sizeof(TOKEN_USER) + SECURITY_MAX_SID_SIZE];
  DWORD size = 0;
  if (!GetTokenInformation(token.get(), TokenUser, info, sizeof(info), &size))
    return {};
  LPWSTR text = nullptr;
  if (!ConvertSidToStringSidW(reinterpret_cast<TOKEN_USER*>(info)->User.Sid,
                              &text))
    return {};
  std::wstring sid(text);
  LocalFree(text);
  return sid;
}

const std::wstring& Scope() {
  static const auto name = [] {
    const auto sid = UserSid(GetCurrentProcess());
    if (sid.empty()) return std::wstring();
    return std::wstring(L"Local\\") + kProduct + L"." + sid;
  }();
  return name;
}

// Never rely on a window title, the generic Flutter window class or a PID
// alone. Reject other sessions, users, inaccessible images and unrelated apps.
bool IsPeer(DWORD pid, bool allow_other_copy = false) {
  if (!pid || pid == GetCurrentProcessId()) return false;
  Handle peer(OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid));
  DWORD local_session = 0;
  DWORD peer_session = 0;
  if (!peer || !ProcessIdToSessionId(pid, &peer_session) ||
      !ProcessIdToSessionId(GetCurrentProcessId(), &local_session) ||
      peer_session != local_session ||
      UserSid(peer.get()) != UserSid(GetCurrentProcess()))
    return false;

  auto image = [](HANDLE process) {
    std::wstring path(documents::kMaxPathChars, L'\0');
    DWORD length = static_cast<DWORD>(path.size());
    if (!QueryFullProcessImageNameW(process, 0, path.data(), &length))
      return std::wstring();
    path.resize(length);
    return path;
  };
  const auto ours = image(GetCurrentProcess());
  const auto theirs = image(peer.get());
  if (ours.empty() || theirs.empty()) return false;
  if (_wcsicmp(ours.c_str(), theirs.c_str()) == 0) return true;
  // A second installation may bring the running product forward but never
  // receives or supplies document arguments across installation boundaries.
  if (!allow_other_copy) return false;
  const auto our_name = wcsrchr(ours.c_str(), L'\\');
  const auto their_name = wcsrchr(theirs.c_str(), L'\\');
  return our_name && their_name && _wcsicmp(our_name, their_name) == 0;
}

// One fixed-size, short-lived, page-file mapping per secondary process. It
// disappears when the sender returns or crashes. Concurrent launches cannot
// overwrite each other's requests. OpenWMI has no document payload.
struct Request {
  LONG claimed;
#if OPENMEISTER_DOCUMENT_PRODUCT
  wchar_t arguments[documents::kMaxPathChars];
  wchar_t directory[documents::kMaxPathChars];
#endif
};

struct Unmap {
  void operator()(Request* request) const { UnmapViewOfFile(request); }
};
using View = std::unique_ptr<Request, Unmap>;

View Map(HANDLE handle) {
  return View(static_cast<Request*>(MapViewOfFile(
      handle, FILE_MAP_WRITE, 0, 0, sizeof(Request))));
}

std::wstring RequestName(DWORD pid) {
  return Scope() + L".launch." + std::to_wstring(pid);
}

struct Target {
  HWND window = nullptr;
  DWORD pid = 0;
};

BOOL CALLBACK FindOwner(HWND window, LPARAM context) {
  if (!GetPropW(window, Scope().c_str())) return TRUE;
  DWORD pid = 0;
  GetWindowThreadProcessId(window, &pid);
  if (!IsPeer(pid, true)) return TRUE;
  *reinterpret_cast<Target*>(context) = {window, pid};
  return FALSE;
}

bool Forward(const Target& target, DWORD timeout) {
  if (!IsPeer(target.pid)) {
    if (IsIconic(target.window)) ShowWindowAsync(target.window, SW_RESTORE);
    SetForegroundWindow(target.window);
#if OPENMEISTER_DOCUMENT_PRODUCT
    int count = 0;
    auto args = CommandLineToArgvW(GetCommandLineW(), &count);
    if (!args) return false;
    LocalFree(args);
    if (count > 1) return false;  // Do not signal a successful file handoff.
#endif
    return true;
  }
  const DWORD pid = GetCurrentProcessId();
  const auto name = RequestName(pid);
  Handle mapping(CreateFileMappingW(INVALID_HANDLE_VALUE, nullptr,
                                    PAGE_READWRITE, 0, sizeof(Request),
                                    name.c_str()));
  if (!mapping || GetLastError() == ERROR_ALREADY_EXISTS) return false;
  auto request = Map(mapping.get());
  if (!request) return false;
#if OPENMEISTER_DOCUMENT_PRODUCT
  // Preserve the launching process's current directory for relative paths.
  // CommandLineToArgvW in DocumentReceiver parses this as data only.
  const auto command = GetCommandLineW();
  const auto length = wcslen(command);
  if (length >= documents::kMaxPathChars) return false;
  std::copy_n(command, length + 1, request->arguments);
  const DWORD cwd = GetCurrentDirectoryW(
      static_cast<DWORD>(documents::kMaxPathChars), request->directory);
  if (!cwd || cwd >= documents::kMaxPathChars) request->directory[0] = 0;
#endif
  InterlockedExchange(&request->claimed, 1);
  AllowSetForegroundWindow(target.pid);
  DWORD_PTR accepted = 0;
  // Never retry after handoff. A slow primary could have queued the paths
  // before timing out, and replaying them would create duplicate imports.
  return SendMessageTimeoutW(target.window, SingleInstance::Message(), pid, 0,
                             SMTO_BLOCK | SMTO_ABORTIFHUNG | SMTO_ERRORONEXIT,
                             timeout, &accepted) && accepted == 1 &&
         InterlockedCompareExchange(&request->claimed, 0, 0) == 2;
}
}  // namespace

SingleInstance::~SingleInstance() {
  if (owned_) ReleaseMutex(mutex_);
  if (mutex_) CloseHandle(mutex_);
}

SingleInstance::Result SingleInstance::Acquire() {
  if (Scope().empty() || !Message()) return Result::failed;
  mutex_ = CreateMutexW(nullptr, TRUE, Scope().c_str());
  if (!mutex_) return Result::failed;
  owned_ = GetLastError() != ERROR_ALREADY_EXISTS;

  // The first process may still be creating its Flutter window. If it exits
  // before publication, exactly one waiter takes over (also after a crash).
  const auto deadline = GetTickCount64() + 10000;
  while (!owned_) {
    const DWORD status = WaitForSingleObject(mutex_, 25);
    if (status == WAIT_OBJECT_0 || status == WAIT_ABANDONED) {
      owned_ = true;
      break;
    }
    const auto now = GetTickCount64();
    if (status != WAIT_TIMEOUT || now >= deadline) return Result::failed;
    Target target;
    EnumWindows(FindOwner, reinterpret_cast<LPARAM>(&target));
    if (target.window) {
      return Forward(target, static_cast<DWORD>(deadline - now))
                 ? Result::forwarded
                 : Result::failed;
    }
  }
  return Result::primary;
}

bool SingleInstance::Publish(HWND window) const {
  // Window properties belong to the HWND and disappear on destruction.
  return owned_ && SetPropW(window, Scope().c_str(), mutex_);
}

UINT SingleInstance::Message() {
  static const UINT message =
      RegisterWindowMessageW((std::wstring(kProduct) + L".launch.v1").c_str());
  return message;
}

bool SingleInstance::Receive(HWND window, WPARAM sender, std::wstring& arguments,
                             std::wstring& directory) {
  const DWORD pid = static_cast<DWORD>(sender);
  if (sender != pid || !GetPropW(window, Scope().c_str()) || !IsPeer(pid))
    return false;
  Handle mapping(OpenFileMappingW(FILE_MAP_WRITE, FALSE,
                                  RequestName(pid).c_str()));
  if (!mapping) return false;
  auto request = Map(mapping.get());
  if (!request || InterlockedCompareExchange(&request->claimed, 2, 1) != 1)
    return false;
#if OPENMEISTER_DOCUMENT_PRODUCT
  const auto copy = [](const wchar_t* text, std::wstring& value) {
    const auto end = text + documents::kMaxPathChars;
    const auto nul = std::find(text, end, L'\0');
    if (nul == end) return false;
    value.assign(text, nul);
    return true;
  };
  if (!copy(request->arguments, arguments) || arguments.empty() ||
      !copy(request->directory, directory))
    return false;
#else
  (void)arguments;
  (void)directory;
#endif
  if (IsIconic(window)) ShowWindow(window, SW_RESTORE);
  // A modal picker may own input. Windows can decline foreground stealing.
  const auto popup = GetLastActivePopup(window);
  SetForegroundWindow(IsWindowVisible(popup) ? popup : window);
  return true;
}
