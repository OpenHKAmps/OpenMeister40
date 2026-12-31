#ifndef RUNNER_DOCUMENT_RECEIVER_H_
#define RUNNER_DOCUMENT_RECEIVER_H_

#include "document_product.h"

#if OPENMEISTER_DOCUMENT_PRODUCT
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <windows.h>

#include <deque>
#include <memory>
#include <string>

// Owned by FlutterWindow and used only on its platform thread. A worker can
// outlive this object, but never retains a window or a Flutter messenger.
class DocumentReceiver final {
 public:
  DocumentReceiver(HWND window, flutter::BinaryMessenger* messenger);
  ~DocumentReceiver();

  // Called only on the platform thread for cold and forwarded launches.
  bool OpenArguments(const wchar_t* command, const std::wstring& cwd);
  bool HandleMessage(UINT message, WPARAM wparam);

 private:
  struct Job;
  void Enqueue(const wchar_t* input);
  void Pump();
  void Deliver();

  const HWND window_;
  flutter::MethodChannel<> channel_;
  std::deque<std::wstring> paths_;
  std::shared_ptr<Job> current_;
  UINT_PTR timer_ = 0;
  bool ready_ = false;
  bool overflow_ = false;
};
#endif  // OPENMEISTER_DOCUMENT_PRODUCT
#endif  // RUNNER_DOCUMENT_RECEIVER_H_
