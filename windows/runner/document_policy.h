#ifndef RUNNER_DOCUMENT_POLICY_H_
#define RUNNER_DOCUMENT_POLICY_H_

#include <cstddef>
#include <string>
#include <string_view>

// Keep the filename policy independent of Win32 for native fixture tests.
// The caller must also check the backing volume, path components and handle.
namespace documents {
constexpr bool AcceptsSize(long long bytes) {
  return bytes > 0 && bytes <= 4 * 1024 * 1024;
}
constexpr size_t kMaxPaths = 128;
constexpr size_t kMaxPathChars = 32767;

inline std::wstring LowerAscii(std::wstring_view value) {
  std::wstring lower(value);
  for (auto& c : lower) {
    if (c >= L'A' && c <= L'Z') {
      c = static_cast<wchar_t>(c - L'A' + L'a');
    }
  }
  return lower;
}

inline bool AcceptsName(std::wstring_view name, int product) {
  const auto dot = name.rfind(L'.');
  if (dot == std::wstring_view::npos || dot == 0) return false;
  const auto ext = LowerAscii(name.substr(dot));
  // A single .gmp preset carries no reliable model discriminator. Only
  // accept it in the two explicitly selected editors, like their pickers.
  if (ext == L".gmp" || ext == L".syx") return product == 36 || product == 40;
  if (product == 40) {
    return ext == L".gm40memory" || ext == L".gm40";
  }
  return product == 36 && (ext == L".gm36memory" || ext == L".gm36");
}

inline bool IsLocalComponent(std::wstring_view part) {
  if (part.empty() || part.size() > 255 || part.back() == L'.' ||
      part.back() == L' ' ||
      part.find_first_of(L"<>:\"/\\|?*") != std::wstring_view::npos) {
    return false;
  }
  for (const wchar_t c : part) {
    if (c < 32) return false;
  }
  // Win32 treats these as devices even with an extension.
  auto stem = LowerAscii(part.substr(0, part.find(L'.')));
  while (!stem.empty() && stem.back() == L' ') stem.pop_back();
  if (stem == L"con" || stem == L"aux" || stem == L"nul" || stem == L"prn" ||
      stem == L"conin$" || stem == L"conout$") {
    return false;
  }
  return !(
      stem.size() == 4 &&
      (stem.compare(0, 3, L"com") == 0 || stem.compare(0, 3, L"lpt") == 0) &&
      std::wstring_view(L"0123456789\u00b9\u00b2\u00b3").find(stem[3]) !=
          std::wstring_view::npos);
}

// After lexical normalization, accept only an unambiguous drive-rooted path.
// This excludes UNC, NT device namespaces and alternate data streams.
inline bool IsDrivePath(std::wstring_view path) {
  if (path.size() < 4 || path.size() >= kMaxPathChars ||
      path.substr(1, 2) != L":\\" ||
      !((path[0] >= L'A' && path[0] <= L'Z') ||
        (path[0] >= L'a' && path[0] <= L'z'))) {
    return false;
  }
  size_t start = 3;
  // The reader pins one directory handle per level until the leaf opens.
  for (size_t depth = 0; depth < 256; ++depth) {
    const auto end = path.find(L'\\', start);
    if (!IsLocalComponent(path.substr(start, end - start))) return false;
    if (end == std::wstring_view::npos) return true;
    start = end + 1;
  }
  return false;
}
}  // namespace documents

#endif  // RUNNER_DOCUMENT_POLICY_H_
