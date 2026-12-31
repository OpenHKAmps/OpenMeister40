#ifndef RUNNER_SINGLE_INSTANCE_H_
#define RUNNER_SINGLE_INSTANCE_H_

#include <windows.h>

#include <string>

// Held in wWinMain until the Flutter window, engine and plugins are gone.
// A secondary launch never initializes Flutter or opens a device.
class SingleInstance final {
 public:
  enum class Result { primary, forwarded, failed };

  SingleInstance() = default;
  ~SingleInstance();
  SingleInstance(const SingleInstance&) = delete;
  SingleInstance& operator=(const SingleInstance&) = delete;

  Result Acquire();
  bool Publish(HWND window) const;

  // The registered window message contains a PID, never a pointer or command.
  static UINT Message();
  static bool Receive(HWND window, WPARAM sender, std::wstring& arguments,
                      std::wstring& directory);

 private:
  HANDLE mutex_ = nullptr;
  bool owned_ = false;
};

#endif  // RUNNER_SINGLE_INSTANCE_H_
