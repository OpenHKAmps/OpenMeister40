#include "document_receiver.h"

#if OPENMEISTER_DOCUMENT_PRODUCT
#include <flutter/method_result_functions.h>
#include <flutter/standard_method_codec.h>
#include <shellapi.h>

#include <atomic>
#include <utility>
#include <vector>

#include "document_policy.h"
#include "utils.h"

namespace {
using Value = flutter::EncodableValue;
constexpr char kLocalOnly[] = "Choose a regular file on a local drive.";
constexpr char kReadError[] = "Could not read the complete file. Try again.";
constexpr char kBusy[] = "Could not start the import. Try again.";
constexpr DWORD kUnsafeAttributes =
    FILE_ATTRIBUTE_REPARSE_POINT | FILE_ATTRIBUTE_DEVICE |
    FILE_ATTRIBUTE_OFFLINE | FILE_ATTRIBUTE_RECALL_ON_OPEN |
    FILE_ATTRIBUTE_RECALL_ON_DATA_ACCESS;

struct CloseFile {
  void operator()(HANDLE file) const { CloseHandle(file); }
};
using File = std::unique_ptr<void, CloseFile>;

// Use a volume GUID rather than re-resolving a possibly remapped drive letter.
// Inspect each component without following junctions or symbolic links. Hold
// directory handles without write/delete sharing until the leaf is open.
File OpenLocalFile(const std::wstring& path,
                   const std::atomic<bool>& cancelled) {
  const auto root = path.substr(0, 3);
  const UINT type = GetDriveTypeW(root.c_str());
  if (type != DRIVE_FIXED && type != DRIVE_REMOVABLE && type != DRIVE_CDROM &&
      type != DRIVE_RAMDISK) {
    return {};
  }

  wchar_t volume[MAX_PATH] = {};
  if (!GetVolumeNameForVolumeMountPointW(root.c_str(), volume, MAX_PATH)) {
    return {};
  }

  std::vector<File> parents;
  std::wstring component(volume);
  size_t start = 3;
  while (!cancelled.load()) {
    const auto end = path.find(L'\\', start);
    const bool directory = end != std::wstring::npos;
    component.append(path, start, end - start);
    const DWORD flags = FILE_FLAG_OPEN_REPARSE_POINT |
                        FILE_FLAG_OPEN_NO_RECALL |
                        (directory ? FILE_FLAG_BACKUP_SEMANTICS : 0);
    HANDLE raw = CreateFileW(
        component.c_str(), directory ? FILE_READ_ATTRIBUTES : GENERIC_READ,
        FILE_SHARE_READ, nullptr, OPEN_EXISTING, flags, nullptr);
    if (raw == INVALID_HANDLE_VALUE) return {};
    File file(raw);
    BY_HANDLE_FILE_INFORMATION info{};
    if (GetFileType(raw) != FILE_TYPE_DISK ||
        !GetFileInformationByHandle(raw, &info) ||
        (info.dwFileAttributes & kUnsafeAttributes) != 0 ||
        ((info.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) != 0) !=
            directory) {
      return {};
    }
    if (!directory) return file;
    parents.push_back(std::move(file));
    component += L'\\';
    start = end + 1;
  }
  return {};
}
}  // namespace

// One job at a time. A worker publishes the completed buffer atomically.
// The platform thread alone encodes and sends it, then waits for Dart's reply
// before starting another read. Neither callback needs a live HWND or engine.
struct DocumentReceiver::Job {
  enum class Phase { reading, ready, delivering, done };
  std::atomic<Phase> phase{Phase::reading};
  std::atomic<bool> cancelled{false};
  std::wstring input;
  std::string name;
  std::vector<uint8_t> bytes;
  const char* error = nullptr;

  const char* Read() {
    if (input.size() < 4 || input[1] != L':' ||
        (input[2] != L'\\' && input[2] != L'/')) {
      return kLocalOnly;
    }
    std::wstring path(documents::kMaxPathChars, L'\0');
    const DWORD length = GetFullPathNameW(
        input.c_str(), static_cast<DWORD>(path.size()), path.data(), nullptr);
    if (!length || length >= path.size()) return kLocalOnly;
    path.resize(length);
    if (!documents::IsDrivePath(path)) return kLocalOnly;
    const auto basename = path.substr(path.rfind(L'\\') + 1);
    if (!documents::AcceptsName(basename, OPENMEISTER_DOCUMENT_PRODUCT)) {
      return "This file type is not supported by this editor.";
    }
    name = Utf8FromUtf16(basename.c_str());
    if (name.empty()) return kLocalOnly;

    File file = OpenLocalFile(path, cancelled);
    if (!file) return kLocalOnly;
    LARGE_INTEGER size{};
    if (!GetFileSizeEx(file.get(), &size) || size.QuadPart <= 0)
      return kReadError;
    if (!documents::AcceptsSize(size.QuadPart)) {
      return "File exceeds the 4 MiB import limit.";
    }
    bytes.resize(static_cast<size_t>(size.QuadPart));
    DWORD count = 0;
    if (cancelled.load() ||
        !ReadFile(file.get(), bytes.data(), static_cast<DWORD>(bytes.size()),
                  &count, nullptr) ||
        count != bytes.size()) {
      return kReadError;
    }
    LARGE_INTEGER after{};
    if (!GetFileSizeEx(file.get(), &after) || after.QuadPart != size.QuadPart) {
      return kReadError;
    }
    return nullptr;
  }

  static DWORD WINAPI Run(void* context) {
    std::unique_ptr<std::shared_ptr<Job>> owner(
        static_cast<std::shared_ptr<Job>*>(context));
    auto& job = **owner;
    if (!job.cancelled.load()) {
      job.error = job.Read();
      job.phase = Phase::ready;
    }
    return 0;
  }
};

DocumentReceiver::DocumentReceiver(HWND window,
                                   flutter::BinaryMessenger* messenger)
    : window_(window),
      channel_(messenger, "org.openhkamp.openmeister40/documents",
               &flutter::StandardMethodCodec::GetInstance()) {
  // Capture the directory now, before any dialog can change it.
  std::wstring cwd(documents::kMaxPathChars, L'\0');
  const DWORD length =
      GetCurrentDirectoryW(static_cast<DWORD>(cwd.size()), cwd.data());
  cwd.resize(length < cwd.size() ? length : 0);
  OpenArguments(GetCommandLineW(), cwd);
  channel_.SetMethodCallHandler(
      [this](const flutter::MethodCall<>& call,
             std::unique_ptr<flutter::MethodResult<>> result) {
        if (call.method_name() != "ready") {
          result->NotImplemented();
          return;
        }
        ready_ = true;
        result->Success();
        Pump();
      });
  DragAcceptFiles(window_, TRUE);
}

bool DocumentReceiver::OpenArguments(const wchar_t* command,
                                     const std::wstring& cwd) {
  int count = 0;
  wchar_t** args = CommandLineToArgvW(command, &count);
  if (!args) return false;
  for (int i = 1; i < count && !overflow_; ++i) {
    const std::wstring_view arg(args[i]);
    if (arg.empty() || arg.front() == L'-') continue;
    if (arg.front() != L'/' && arg.front() != L'\\' &&
        arg.find(L':') == std::wstring_view::npos && !cwd.empty()) {
      const auto path = cwd + L"\\" + args[i];
      Enqueue(path.c_str());
    } else {
      Enqueue(args[i]);
    }
  }
  LocalFree(args);
  Pump();
  return true;
}

DocumentReceiver::~DocumentReceiver() {
  DragAcceptFiles(window_, FALSE);
  if (timer_) KillTimer(window_, timer_);
  if (current_) current_->cancelled = true;
  channel_.SetMethodCallHandler(nullptr);
}

void DocumentReceiver::Enqueue(const wchar_t* input) {
  if (paths_.size() + (current_ ? 1u : 0u) >= documents::kMaxPaths) {
    overflow_ = true;
  } else {
    paths_.emplace_back(input);
  }
}

bool DocumentReceiver::HandleMessage(UINT message, WPARAM wparam) {
  if (message == WM_DROPFILES) {
    const auto drop = reinterpret_cast<HDROP>(wparam);
    const UINT count = DragQueryFileW(drop, 0xffffffffu, nullptr, 0);
    for (UINT i = 0; i < count && !overflow_; ++i) {
      const UINT length = DragQueryFileW(drop, i, nullptr, 0);
      if (!length || length >= documents::kMaxPathChars) {
        Enqueue(L"");
        continue;
      }
      std::wstring path(length + 1, L'\0');
      const UINT copied = DragQueryFileW(drop, i, path.data(), length + 1);
      Enqueue(copied == length ? path.c_str() : L"");
    }
    DragFinish(drop);
    Pump();
    return true;
  }
  if (message == WM_TIMER && timer_ && wparam == timer_) {
    Pump();
    return true;
  }
  return false;
}

void DocumentReceiver::Pump() {
  if (!ready_) return;
  if (current_) {
    const auto phase = current_->phase.load();
    if (phase == Job::Phase::ready) Deliver();
    if (phase != Job::Phase::done) return;
    current_.reset();
  }
  if (paths_.empty() && !overflow_) {
    if (timer_) KillTimer(window_, timer_);
    timer_ = 0;
    return;
  }
  // Only poll while a job or a Dart acknowledgement is outstanding. Unlike
  // posting a pointer from a worker, no stale notification owns a payload.
  if (!timer_) {
    timer_ = SetTimer(window_, reinterpret_cast<UINT_PTR>(this), 16, nullptr);
    if (!timer_) {
      paths_.clear();
      overflow_ = false;
      channel_.InvokeMethod("error", std::make_unique<Value>(kBusy));
      return;
    }
  }
  current_ = std::make_shared<Job>();
  if (paths_.empty()) {
    overflow_ = false;
    current_->error = "Too many files. Import up to 128 files at a time.";
    Deliver();
    return;
  }
  current_->input = std::move(paths_.front());
  paths_.pop_front();
  auto* owner = new std::shared_ptr<Job>(current_);
  if (!QueueUserWorkItem(Job::Run, owner, WT_EXECUTEDEFAULT)) {
    delete owner;
    current_->error = kBusy;
    Deliver();
  }
}

void DocumentReceiver::Deliver() {
  const auto job = current_;
  job->phase = Job::Phase::delivering;
  const auto done = [job]() { job->phase = Job::Phase::done; };
  auto reply = std::make_unique<flutter::MethodResultFunctions<>>(
      [done](const Value*) { done(); },
      [done](const std::string&, const std::string&, const Value*) { done(); },
      done);
  if (job->error) {
    channel_.InvokeMethod("error", std::make_unique<Value>(job->error),
                          std::move(reply));
    return;
  }
  flutter::EncodableMap envelope;
  envelope.emplace(Value("name"), Value(std::move(job->name)));
  envelope.emplace(Value("bytes"), Value(std::move(job->bytes)));
  channel_.InvokeMethod("open", std::make_unique<Value>(std::move(envelope)),
                        std::move(reply));
}
#endif  // OPENMEISTER_DOCUMENT_PRODUCT
